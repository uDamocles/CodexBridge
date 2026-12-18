package main

import (
	"bytes"
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	defaultBrokerAddress   = "10.14.0.1:8787"
	defaultControlAddress  = "127.0.0.1:8786"
	maxBrokerEvents        = 4000
	registrationStaleAfter = 12 * time.Second
)

type sessionRegistration struct {
	Model            string               `json:"model,omitempty"`
	ReasoningEffort  string               `json:"reasoningEffort,omitempty"`
	TurnStartedAt    *time.Time           `json:"turnStartedAt,omitempty"`
	DisplayName      string               `json:"displayName,omitempty"`
	LastActivity     time.Time            `json:"lastActivity,omitempty"`
	SessionID        string               `json:"sessionId"`
	ProjectID        string               `json:"projectId"`
	ProjectName      string               `json:"projectName"`
	ProjectDirectory string               `json:"projectDirectory"`
	Source           string               `json:"source,omitempty"`
	CallbackURL      string               `json:"callbackUrl"`
	CallbackSecret   string               `json:"callbackSecret"`
	HasState         bool                 `json:"hasState,omitempty"`
	Connected        bool                 `json:"connected,omitempty"`
	ThreadID         string               `json:"threadId,omitempty"`
	TurnID           string               `json:"turnId,omitempty"`
	TurnInProgress   bool                 `json:"turnInProgress,omitempty"`
	Approvals        []registeredApproval `json:"approvals,omitempty"`
	ProtocolVersion  int                  `json:"protocolVersion,omitempty"`
}

type registeredApproval struct {
	Value approval        `json:"value"`
	RPCID json.RawMessage `json:"rpcId"`
}

type connectionUpdate struct {
	Connected bool `json:"connected"`
}

type sleepInhibitionUpdate struct {
	Enabled *bool `json:"enabled"`
}

type conversationNameUpdate struct {
	Name string `json:"name"`
}

type pushDeviceRegistration struct {
	Token    string `json:"token"`
	Platform string `json:"platform"`
	DeviceID string `json:"deviceId"`
}

type proxyCommand struct {
	Mode       string          `json:"mode,omitempty"`
	PlanID     string          `json:"planId,omitempty"`
	Action     string          `json:"action"`
	Text       string          `json:"text,omitempty"`
	ImagePath  string          `json:"imagePath,omitempty"`
	ImagePaths []string        `json:"imagePaths,omitempty"`
	ThreadID   string          `json:"threadId,omitempty"`
	TurnID     string          `json:"turnId,omitempty"`
	RPCID      json.RawMessage `json:"rpcId,omitempty"`
	Result     json.RawMessage `json:"result,omitempty"`
}

type brokerSession struct {
	id                     string
	cfg                    config
	hub                    *hub
	source                 string
	canPrompt              bool
	canInterrupt           bool
	canApprove             bool
	callbackURL            string
	callbackSecret         string
	lastActivity           time.Time
	activityVerified       bool
	lastUserItem           string
	lastSeen               time.Time
	protocolVersion        int
	console                *consoleConnection
	displayName            string
	automaticName          string
	archived               bool
	favorite               bool
	managed                bool
	nativeArchived         bool
	clearFavoriteOnRestore bool
}

type promptPreview struct {
	sessionID, path, thumbnail string
}

type brokerRegistry struct {
	previews    []promptPreview
	mu          sync.RWMutex
	namesMu     sync.Mutex
	catalogMu   sync.Mutex
	sessions    map[string]*brokerSession
	closed      map[string]struct{}
	sequence    int64
	events      []bridgeEvent
	subscribers map[chan bridgeEvent]struct{}
	names       *conversationNameStore
	catalog     *conversationCatalog
	console     *consoleConnection
	onPublish   func(string, bridgeEvent)
}

func newBrokerRegistry() *brokerRegistry {
	return newBrokerRegistryWithNames(newConversationNameStore(""))
}

func newBrokerRegistryWithNames(names *conversationNameStore) *brokerRegistry {
	return &brokerRegistry{
		sessions:    make(map[string]*brokerSession),
		closed:      make(map[string]struct{}),
		sequence:    time.Now().UnixNano(),
		subscribers: make(map[chan bridgeEvent]struct{}),
		names:       names,
		catalog:     newConversationCatalog(""),
	}
}

func (r *brokerRegistry) register(input sessionRegistration) (*brokerSession, error) {
	input.Source = strings.TrimSpace(input.Source)
	if input.Source == "" {
		input.Source = "intellij"
	}
	if input.SessionID == "" || input.ProjectDirectory == "" ||
		(input.Source != "console" && (input.CallbackURL == "" || len(input.CallbackSecret) < 32)) {
		return nil, errors.New("invalid session registration")
	}
	cfg := config{
		ProjectID:        input.ProjectID,
		ProjectName:      input.ProjectName,
		ProjectDirectory: input.ProjectDirectory,
	}
	if cfg.ProjectID == "" {
		cfg.ProjectID = input.ProjectDirectory
	}
	if cfg.ProjectName == "" {
		cfg.ProjectName = cfg.ProjectID
	}

	r.mu.Lock()
	if _, wasClosed := r.closed[input.SessionID]; wasClosed {
		r.mu.Unlock()
		return nil, errors.New("session was closed from the mobile application")
	}
	session := r.sessions[input.SessionID]
	if session == nil {
		session = &brokerSession{
			id:            input.SessionID,
			cfg:           cfg,
			hub:           newHub(cfg),
			source:        input.Source,
			lastActivity:  time.Now().UTC(),
			displayName:   r.names.Get(input.SessionID),
			automaticName: consoleConversationTitle(input.DisplayName),
		}
		if !input.LastActivity.IsZero() {
			session.lastActivity = input.LastActivity
		}
		// Opening saved history must not undo an archive or a star.
		if record := r.catalog.lookup(input.SessionID); record.IndexedOnly {
			session.archived, session.favorite = record.Archived, record.Favorite
			if record.RestoredAt != nil && record.RestoredAt.After(session.lastActivity) {
				session.lastActivity, session.activityVerified = *record.RestoredAt, true
			}
		}
		session.hub.setPublisher(func(event bridgeEvent) {
			r.publish(input.SessionID, event)
		})
		r.sessions[input.SessionID] = session
	} else {
		session.cfg = cfg
		session.hub.configureProject(cfg)
		session.source = input.Source
	}
	session.canPrompt = input.Source != "console" || session.console != nil
	session.canInterrupt = session.canPrompt
	session.canApprove = session.canPrompt
	session.callbackURL = strings.TrimRight(input.CallbackURL, "/")
	session.callbackSecret = input.CallbackSecret
	session.lastSeen = time.Now().UTC()
	session.protocolVersion = input.ProtocolVersion
	r.mu.Unlock()
	session.hub.setModel(input.Model, input.ReasoningEffort)
	if input.HasState {
		session.hub.restoreConversationState(input.ThreadID, input.TurnID, input.TurnInProgress)
		session.hub.restoreApprovals(input.Approvals)
		if input.TurnInProgress && input.TurnStartedAt != nil {
			session.hub.mu.Lock()
			session.hub.turnStartedAt = *input.TurnStartedAt
			session.hub.mu.Unlock()
		}
		session.hub.setConnected(input.Connected)
	} else {
		session.hub.setConnected(true)
	}
	if !input.LastActivity.IsZero() {
		r.mu.Lock()
		if !session.activityVerified && input.LastActivity.After(session.lastActivity) {
			session.lastActivity = input.LastActivity
		}
		r.mu.Unlock()
	}
	return session, nil
}

// The localImage echo can arrive either before or after the prompt response.
// Keep only a bounded set of thumbnails in memory, scoped to their session.
func (r *brokerRegistry) rememberPreview(preview promptPreview) {
	if preview.thumbnail == "" || preview.path == "" {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.previews) == 64 {
		r.previews = r.previews[1:]
	}
	r.previews = append(r.previews, preview)
}

func (r *brokerRegistry) attachPreviewsLocked(event *bridgeEvent) {
	if event.Method != "item/started" && event.Method != "item/completed" {
		return
	}
	if !bytes.Contains(event.Data, []byte(`"userMessage"`)) {
		return
	}
	params := decodeObject(event.Data)
	item, _ := params["item"].(map[string]any)
	if item["type"] != "userMessage" {
		return
	}
	parts, _ := item["content"].([]any)
	changed := false
	for _, raw := range parts {
		part, _ := raw.(map[string]any)
		if part["type"] != "localImage" {
			continue
		}
		path, _ := part["path"].(string)
		for i := len(r.previews) - 1; i >= 0; i-- {
			preview := r.previews[i]
			if preview.sessionID == event.SessionID && preview.path == path {
				part["thumbnail"] = preview.thumbnail
				break
			}
		}
		delete(part, "path")
		changed = true
	}
	if changed {
		event.Data = mustJSON(params)
	}
}

// Only a completed Codex imageView supplies a filename. Client prompts and
// localImage echoes never cause a file read. Decode outside the registry lock.
func (r *brokerRegistry) attachViewedImage(sessionID string, event *bridgeEvent) {
	if event.Method != "item/completed" || !bytes.Contains(event.Data, []byte(`"imageView"`)) {
		return
	}
	params := decodeObject(event.Data)
	item, _ := params["item"].(map[string]any)
	if item["type"] != "imageView" || stringValue(item, "id") == "" {
		return
	}
	r.mu.RLock()
	var project string
	if session := r.sessions[sessionID]; session != nil {
		project = session.cfg.ProjectDirectory
	}
	r.mu.RUnlock()
	if project == "" {
		return
	}
	path := stringValue(item, "path")
	data := readViewedImage(project, path)
	if preview := imageThumbnail(data); preview != "" {
		event.viewedImage = &viewedImageReference{path: path, digest: imageDigest(data)}
		item["imageRef"] = event.viewedImage.digest
		item["thumbnail"] = preview
		event.Data = mustJSON(params)
	}
}

func liveUserMessage(event bridgeEvent) bool {
	if event.Replayed || (event.Method != "item/started" && event.Method != "item/completed") ||
		!bytes.Contains(event.Data, []byte(`"userMessage"`)) {
		return false
	}
	var params struct {
		Item struct {
			Type    string
			Content json.RawMessage
		}
	}
	if json.Unmarshal(event.Data, &params) != nil || params.Item.Type != "userMessage" {
		return false
	}
	var text string
	var parts []json.RawMessage
	return (json.Unmarshal(params.Item.Content, &text) == nil && strings.TrimSpace(text) != "") ||
		(json.Unmarshal(params.Item.Content, &parts) == nil && len(parts) != 0)
}

func (r *brokerRegistry) publish(sessionID string, event bridgeEvent) {
	userMessage := liveUserMessage(event)
	saveActivity := false
	r.attachViewedImage(sessionID, &event)
	r.mu.Lock()
	r.sequence++
	event.Sequence = r.sequence
	event.SessionID = sessionID
	r.attachPreviewsLocked(&event)
	r.events = append(r.events, event)
	if len(r.events) > maxBrokerEvents {
		r.events = append([]bridgeEvent(nil), r.events[len(r.events)-maxBrokerEvents:]...)
	}
	if session := r.sessions[sessionID]; session != nil {
		if userMessage && event.ItemID != "" {
			userMessage = session.lastUserItem != event.ItemID
			session.lastUserItem = event.ItemID
		}
		if !event.Replayed {
			switch event.Kind {
			case "turn_started", "turn_completed", "approval", "approval_resolved":
				saveActivity = true
			}
			if (saveActivity || isTurnActivityMethod(event.Method)) && event.At.After(session.lastActivity) {
				session.lastActivity = event.At
				session.activityVerified = true
			}
		}
	}
	for subscriber := range r.subscribers {
		select {
		case subscriber <- event:
		default:
		}
	}
	r.mu.Unlock()
	if userMessage {
		r.recordUserPrompt(sessionID, event.At)
	} else if saveActivity {
		if err := r.persistSession(sessionID, nil); err != nil {
			log.Printf("preserve conversation activity: %v", err)
		}
	}
	if r.onPublish != nil {
		r.onPublish(sessionID, event)
	}
}

func (r *brokerRegistry) snapshot(since int64) brokerSnapshot {
	type sessionView struct {
		session      *brokerSession
		summary      sessionSummary
		lastActivity time.Time
		lastSeen     time.Time
		displayName  string
	}
	r.mu.RLock()
	sessions := make([]sessionView, 0, len(r.sessions))
	for _, session := range r.sessions {
		displayName := session.displayName
		if strings.TrimSpace(displayName) == "" {
			displayName = session.automaticName
		}
		sessions = append(sessions, sessionView{
			session: session, lastActivity: session.lastActivity,
			lastSeen: session.lastSeen, displayName: displayName,
			summary: sessionSummary{SessionID: session.id, Source: session.source,
				CanOpenTerminal: session.console != nil && !session.archived,
				Archived:        session.archived, Favorite: session.favorite,
				CanPrompt: session.canPrompt, CanInterrupt: session.canInterrupt, CanApprove: session.canApprove},
		})
	}
	events := make([]bridgeEvent, 0, len(r.events))
	for _, event := range r.events {
		if event.Sequence > since {
			events = append(events, event)
		}
	}
	lastSequence := r.sequence
	r.mu.RUnlock()

	summaries := make([]sessionSummary, 0, len(sessions))
	for _, view := range sessions {
		session := view.session
		snapshot := session.hub.snapshot(0)
		connected := snapshot.Connected
		if view.summary.Source != "console" {
			connected = connected && time.Since(view.lastSeen) <= registrationStaleAfter
		}
		summaries = append(summaries, sessionSummary{
			SessionID:         session.id,
			CollaborationMode: snapshot.CollaborationMode, PlanID: snapshot.PlanID, ImplementationTurn: snapshot.ImplementationTurn,
			Archived: view.summary.Archived, Favorite: view.summary.Favorite,
			CanOpenTerminal:  view.summary.CanOpenTerminal,
			ProjectID:        snapshot.ProjectID,
			ProjectName:      snapshot.ProjectName,
			ProjectDirectory: snapshot.ProjectDirectory,
			Model:            snapshot.Model, ReasoningEffort: snapshot.ReasoningEffort,
			Source:           view.summary.Source,
			CanPrompt:        view.summary.CanPrompt,
			CanInterrupt:     view.summary.CanInterrupt,
			CanApprove:       view.summary.CanApprove,
			DisplayName:      view.displayName,
			Connected:        connected,
			ThreadID:         snapshot.ThreadID,
			TurnID:           snapshot.TurnID,
			TurnStartedAt:    snapshot.TurnStartedAt,
			TurnInProgress:   snapshot.TurnInProgress,
			PendingApprovals: len(snapshot.Approvals),
			Approvals:        snapshot.Approvals,
			LastActivity:     view.lastActivity,
		})
	}
	sort.Slice(summaries, func(i, j int) bool {
		return summaries[i].LastActivity.After(summaries[j].LastActivity)
	})
	return brokerSnapshot{LastSequence: lastSequence, Sessions: summaries, Events: events}
}

func (r *brokerRegistry) subscribe(since int64) (<-chan bridgeEvent, func()) {
	r.mu.Lock()
	backlog := 0
	for _, event := range r.events {
		if event.Sequence > since {
			backlog++
		}
	}
	channel := make(chan bridgeEvent, backlog+256)
	for _, event := range r.events {
		if event.Sequence > since {
			channel <- event
		}
	}
	r.subscribers[channel] = struct{}{}
	r.mu.Unlock()
	return channel, func() {
		r.mu.Lock()
		if _, exists := r.subscribers[channel]; exists {
			delete(r.subscribers, channel)
			close(channel)
		}
		r.mu.Unlock()
	}
}

func (r *brokerRegistry) session(id string) (*brokerSession, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	session, ok := r.sessions[id]
	return session, ok
}

func (r *brokerRegistry) sessionProtocolVersion(id string) (int, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	session, ok := r.sessions[id]
	if !ok {
		return 0, false
	}
	return session.protocolVersion, true
}

func (r *brokerRegistry) renameSession(id, name string) error {
	r.namesMu.Lock()
	defer r.namesMu.Unlock()
	r.mu.Lock()
	session, ok := r.sessions[id]
	if !ok {
		r.mu.Unlock()
		return errors.New("unknown session")
	}
	r.mu.Unlock()
	if err := r.names.Set(id, name); err != nil {
		return err
	}
	r.mu.Lock()
	if current, exists := r.sessions[id]; exists && current == session {
		current.displayName = name
		r.mu.Unlock()
		r.publish(id, bridgeEvent{
			At:   time.Now().UTC(),
			Kind: "conversation_renamed",
			Text: name,
		})
		return nil
	}
	r.mu.Unlock()
	_ = r.names.Delete(id)
	return errors.New("unknown session")
}

func (r *brokerRegistry) setAutomaticSessionName(id, name string) bool {
	name = strings.TrimSpace(name)
	if name == "" {
		return false
	}
	r.mu.Lock()
	session, ok := r.sessions[id]
	if !ok {
		r.mu.Unlock()
		return false
	}
	if session.automaticName == name {
		r.mu.Unlock()
		return false
	}
	session.automaticName = name
	visible := strings.TrimSpace(session.displayName) == ""
	r.mu.Unlock()
	if visible {
		r.publish(id, bridgeEvent{
			At:   time.Now().UTC(),
			Kind: "conversation_renamed",
			Text: name,
		})
	}
	return visible
}

func (r *brokerRegistry) closeSession(id string) (*brokerSession, bool) {
	r.catalogMu.Lock()
	defer r.catalogMu.Unlock()
	r.namesMu.Lock()
	defer r.namesMu.Unlock()
	r.mu.Lock()
	session, ok := r.sessions[id]
	if !ok {
		r.mu.Unlock()
		return nil, false
	}
	// Do not forget a durable archive or managed conversation on a failed write.
	r.mu.Unlock()
	if err := r.catalog.Delete(id); err != nil {
		return nil, false
	}
	r.mu.Lock()
	delete(r.sessions, id)
	r.closed[id] = struct{}{}
	r.sequence++
	event := bridgeEvent{
		Sequence:  r.sequence,
		SessionID: id,
		At:        time.Now().UTC(),
		Kind:      "conversation_closed",
		Text:      "closed from mobile",
	}
	r.events = append(r.events, event)
	if len(r.events) > maxBrokerEvents {
		r.events = append([]bridgeEvent(nil), r.events[len(r.events)-maxBrokerEvents:]...)
	}
	for subscriber := range r.subscribers {
		select {
		case subscriber <- event:
		default:
		}
	}
	r.mu.Unlock()
	_ = r.names.Delete(id)
	return session, true
}

type brokerServer struct {
	reserve       weeklyReserve
	updates       *codexUpdates
	archiveMu     sync.Mutex
	history       historyIndex
	projectScanMu sync.Mutex
	daemonStartMu sync.Mutex
	terminals     *terminalManager
	registry      *brokerRegistry
	auth          *authenticator
	client        *http.Client
	sleep         *sleepManager
	instanceID    string
	restart       func() error
	shutdown      func()
	reloadTunnel  func() error
	push          *pushManager
	eilik         *eilikNotifier
}

func newBrokerServer(token string, sleep *sleepManager) *brokerServer {
	server := &brokerServer{
		terminals:  newTerminalManager(),
		registry:   newBrokerRegistryWithNames(newConversationNameStore(conversationNamesPath())),
		auth:       newAuthenticator(token),
		client:     &http.Client{Timeout: 35 * time.Second},
		sleep:      sleep,
		instanceID: fmt.Sprintf("%d-%d", os.Getpid(), time.Now().UnixNano()),
		push:       newPushManager("", "", sleep.PhoneNotificationsEnabled),
	}
	server.registry.onPublish = server.handlePublishedEvent
	return server
}

func (b *brokerServer) configurePush(manager *pushManager) {
	if manager != nil {
		b.push = manager
	}
}

func (b *brokerServer) handlePublishedEvent(sessionID string, event bridgeEvent) {
	if event.Replayed {
		return
	}
	b.eilik.Enqueue(event)
	session, ok := b.registry.session(sessionID)
	if !ok {
		return
	}
	for _, message := range pushMessagesForEvent(session, event) {
		b.push.Enqueue(message)
	}
}

func (b *brokerServer) externalHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", b.handleHealth)
	mux.HandleFunc("GET /api/v2/snapshot", b.requireBearer(b.handleSnapshot))
	mux.HandleFunc("GET /api/v2/events", b.requireBearer(b.handleEvents))
	mux.HandleFunc("GET /api/v2/settings", b.requireBearer(b.handleSettings))
	mux.HandleFunc("POST /api/v2/settings/sleep", b.requireSigned(b.handleSleepInhibition))
	mux.HandleFunc("POST /api/v2/settings/silent", b.requireSigned(b.handleSilentMode))
	mux.HandleFunc("POST /api/v2/settings/notifications", b.requireSigned(b.handlePhoneNotifications))
	if b.updates != nil {
		mux.HandleFunc("POST /api/v2/settings/codex-updates", b.requireSigned(b.handleCodexUpdate))
	}
	mux.HandleFunc("POST /api/v2/push/devices", b.requireSigned(b.handlePushDeviceRegistration))
	mux.HandleFunc("POST /api/v2/push/devices/remove", b.requireSigned(b.handlePushDeviceRemoval))
	mux.HandleFunc("POST /api/v2/restart", b.requireSigned(b.handleRestart))
	mux.HandleFunc("POST /api/v2/sessions/{session}/mode", b.requireSigned(b.handleCollaborationMode))
	mux.HandleFunc("POST /api/v2/sessions/{session}/prompts", b.requireSigned(b.handlePrompt))
	mux.HandleFunc("POST /api/v2/history/list", b.requireSigned(b.handleHistory))
	mux.HandleFunc("POST /api/v2/history/resume", b.requireSigned(b.handleHistoryResume))
	mux.HandleFunc("POST /api/v2/sessions/{session}/earlier", b.requireSigned(b.handleEarlierTurns))
	mux.HandleFunc("POST /api/v2/settings/archive-days", b.requireSigned(b.handleArchiveDays))
	mux.HandleFunc("POST /api/v2/settings/weekly-reserve", b.requireSigned(b.saveWeeklyReserve))
	mux.HandleFunc("POST /api/v2/projects/roots", b.requireSigned(b.handleProjectRoots))
	mux.HandleFunc("POST /api/v2/projects/scan", b.requireSigned(b.handleProjectScan))
	mux.HandleFunc("POST /api/v2/projects/browse", b.requireSigned(b.handleBrowseFolders))
	mux.HandleFunc("POST /api/v2/sessions", b.requireSigned(b.handleCreateConversation))
	mux.HandleFunc("POST /api/v2/sessions/{session}/favorite", b.requireSigned(b.handleFavoriteConversation))
	mux.HandleFunc("POST /api/v2/sessions/{session}/archive", b.requireSigned(b.handleArchiveConversation))
	mux.HandleFunc("POST /api/v2/sessions/{session}/images/read", b.requireSigned(b.handleViewedImageRead))
	mux.HandleFunc("POST /api/v2/sessions/{session}/files/read", b.requireSigned(b.handleChangedFileRead))
	mux.HandleFunc("POST /api/v2/sessions/{session}/terminals", b.requireSigned(b.handleTerminalStart))
	mux.HandleFunc("GET /api/v2/sessions/{session}/terminals/{terminal}/events", b.requireBearer(b.handleTerminalEvents))
	mux.HandleFunc("POST /api/v2/sessions/{session}/terminals/{terminal}/input", b.requireSigned(b.handleTerminalInput))
	mux.HandleFunc("POST /api/v2/sessions/{session}/terminals/{terminal}/close", b.requireSigned(b.handleTerminalClose))
	mux.HandleFunc("POST /api/v2/sessions/{session}/name", b.requireSigned(b.handleRenameSession))
	mux.HandleFunc("POST /api/v2/sessions/{session}/interrupt", b.requireSigned(b.handleInterrupt))
	mux.HandleFunc("POST /api/v2/sessions/{session}/close", b.requireSigned(b.handleCloseSession))
	mux.HandleFunc("POST /api/v2/sessions/{session}/approvals/{approval}", b.requireSigned(b.handleApproval))
	return securityHeaders(mux)
}

func (b *brokerServer) internalHandler() http.Handler {
	mux := http.NewServeMux()
	localClient := b.externalHandler()
	mux.Handle("/api/v2/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host, _, _ := net.SplitHostPort(r.RemoteAddr)
		if ip := net.ParseIP(host); ip == nil || !ip.IsLoopback() {
			writeError(w, http.StatusUnauthorized, "unauthorized")
			return
		}
		localClient.ServeHTTP(w, r)
	}))
	if b.shutdown != nil {
		mux.HandleFunc("POST /internal/v1/stop", b.requireInternal(func(w http.ResponseWriter, _ *http.Request, _ []byte) {
			w.WriteHeader(http.StatusAccepted)
			b.shutdown()
		}))
	}
	mux.HandleFunc("GET /internal/healthz", b.requireInternal(b.handleInternalHealth))
	mux.HandleFunc("GET /internal/v1/snapshot", b.requireInternal(b.handleSnapshot))
	mux.HandleFunc("POST /internal/v1/settings/sleep", b.requireInternal(b.handleSleepInhibition))
	mux.HandleFunc("POST /internal/v1/settings/silent", b.requireInternal(b.handleSilentMode))
	mux.HandleFunc("POST /internal/v1/settings/notifications", b.requireInternal(b.handlePhoneNotifications))
	mux.HandleFunc("POST /internal/v1/tunnel/reload", b.requireInternal(b.handleTunnelReload))
	mux.HandleFunc("POST /api/v2/restart", b.requireSigned(b.handleRestart))
	mux.HandleFunc("POST /internal/v1/sessions", b.requireInternal(b.handleRegistration))
	mux.HandleFunc("POST /internal/v1/eilik", b.requireInternal(b.handleEilikNotice))
	mux.HandleFunc("POST /internal/v1/hooks", b.requireInternal(b.handleConsoleHook))
	mux.HandleFunc("POST /internal/v1/sessions/{session}/events", b.requireInternal(b.handleInternalEvent))
	mux.HandleFunc("POST /internal/v1/sessions/{session}/connection", b.requireInternal(b.handleConnection))
	mux.HandleFunc("POST /internal/v1/sessions/{session}/close", b.requireInternal(b.handleCloseSession))
	return mux
}

func (b *brokerServer) handleHealth(response http.ResponseWriter, _ *http.Request) {
	snapshot := b.registry.snapshot(0)
	settings := b.sleep.Status()
	writeJSON(response, http.StatusOK, map[string]any{
		"ok": true, "apiVersion": 2, "sessions": len(snapshot.Sessions),
		"instanceId": b.instanceID, "settings": settings, "push": b.push.Status(),
	})
}

func (b *brokerServer) handleInternalHealth(response http.ResponseWriter, request *http.Request, _ []byte) {
	b.handleHealth(response, request)
}

func (b *brokerServer) handleSnapshot(response http.ResponseWriter, request *http.Request, _ []byte) {
	since, _ := strconv.ParseInt(request.URL.Query().Get("since"), 10, 64)
	snapshot := b.registry.snapshot(since)
	b.registry.mu.RLock()
	console := b.registry.console
	snapshot.CanCreateConversations = console != nil
	b.registry.mu.RUnlock()
	if !snapshot.CanCreateConversations {
		_, err := codexTerminalBinary(config{})
		snapshot.CanCreateConversations = err == nil
	}
	snapshot.InstanceID = b.instanceID
	snapshot.WeeklyReserve = b.reserve.percent()
	if console != nil {
		snapshot.WeeklyLimit = console.weekly.snapshot()
	}
	snapshot.HistoryVersion = b.history.version()
	snapshot.Settings = b.sleep.Status()
	if b.updates != nil {
		status := b.updates.snapshot()
		snapshot.CodexUpdate = &status
	}
	snapshot.Push = b.push.Status()
	writeJSON(response, http.StatusOK, snapshot)
}

func (b *brokerServer) handlePushDeviceRegistration(response http.ResponseWriter, _ *http.Request, body []byte) {
	var input pushDeviceRegistration
	if json.Unmarshal(body, &input) != nil {
		writeError(response, http.StatusBadRequest, "invalid push device registration")
		return
	}
	status, err := b.push.Register(
		input.Token,
		strings.ToLower(strings.TrimSpace(input.Platform)),
		input.DeviceID,
	)
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(response, http.StatusOK, status)
}

func (b *brokerServer) handlePushDeviceRemoval(response http.ResponseWriter, _ *http.Request, body []byte) {
	var input pushDeviceRegistration
	if json.Unmarshal(body, &input) != nil {
		writeError(response, http.StatusBadRequest, "invalid push device removal")
		return
	}
	status, err := b.push.Unregister(input.Token, strings.ToLower(strings.TrimSpace(input.Platform)))
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(response, http.StatusOK, status)
}

func (b *brokerServer) handleRestart(response http.ResponseWriter, _ *http.Request, _ []byte) {
	if b.restart == nil {
		writeError(response, http.StatusServiceUnavailable, "backend restart is unavailable")
		return
	}
	// Retain routing metadata for inactive, hook-discovered conversations too.
	for _, session := range b.registry.snapshot(0).Sessions {
		if err := b.registry.persistSession(session.SessionID, nil); err != nil {
			writeError(response, http.StatusInternalServerError, "cannot preserve conversation metadata before restart")
			return
		}
	}
	if err := b.restart(); err != nil {
		writeError(response, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(response, http.StatusAccepted, map[string]any{
		"accepted":           true,
		"previousInstanceId": b.instanceID,
	})
}

func (b *brokerServer) handleTunnelReload(response http.ResponseWriter, _ *http.Request, _ []byte) {
	if b.reloadTunnel == nil {
		writeError(response, http.StatusServiceUnavailable, "tunnel reload is unavailable")
		return
	}
	if err := b.reloadTunnel(); err != nil {
		writeError(response, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(response, http.StatusOK, map[string]any{
		"reloaded":   true,
		"instanceId": b.instanceID,
		"sessions":   len(b.registry.snapshot(0).Sessions),
	})
}

func (b *brokerServer) handleSettings(response http.ResponseWriter, _ *http.Request, _ []byte) {
	writeJSON(response, http.StatusOK, b.sleep.Status())
}

func (b *brokerServer) handleSleepInhibition(response http.ResponseWriter, _ *http.Request, body []byte) {
	var update sleepInhibitionUpdate
	if json.Unmarshal(body, &update) != nil || update.Enabled == nil {
		writeError(response, http.StatusBadRequest, "enabled must be a boolean")
		return
	}
	status, err := b.sleep.SetEnabled(*update.Enabled)
	if err != nil {
		writeError(response, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(response, http.StatusOK, status)
}

func (b *brokerServer) handleSilentMode(response http.ResponseWriter, _ *http.Request, body []byte) {
	var update sleepInhibitionUpdate
	if json.Unmarshal(body, &update) != nil || update.Enabled == nil {
		writeError(response, http.StatusBadRequest, "enabled must be a boolean")
		return
	}
	status, err := b.sleep.SetSilentMode(*update.Enabled)
	if err != nil {
		writeError(response, http.StatusInternalServerError, err.Error())
		return
	}
	b.registry.publish("", bridgeEvent{Kind: "notification_settings", At: time.Now().UTC(), Data: mustJSON(status)})
	writeJSON(response, http.StatusOK, status)
}

func (b *brokerServer) handlePhoneNotifications(response http.ResponseWriter, _ *http.Request, body []byte) {
	var update sleepInhibitionUpdate
	if json.Unmarshal(body, &update) != nil || update.Enabled == nil {
		writeError(response, http.StatusBadRequest, "enabled must be a boolean")
		return
	}
	status, err := b.sleep.SetPhoneNotifications(*update.Enabled)
	if err != nil {
		writeError(response, http.StatusInternalServerError, err.Error())
		return
	}
	b.registry.publish("", bridgeEvent{Kind: "notification_settings", At: time.Now().UTC(), Data: mustJSON(status)})
	writeJSON(response, http.StatusOK, status)
}

func (b *brokerServer) handleEvents(response http.ResponseWriter, request *http.Request, _ []byte) {
	flusher, ok := response.(http.Flusher)
	if !ok {
		http.Error(response, "streaming unavailable", http.StatusInternalServerError)
		return
	}
	since, _ := strconv.ParseInt(request.URL.Query().Get("since"), 10, 64)
	if value := request.Header.Get("Last-Event-ID"); value != "" {
		if parsed, err := strconv.ParseInt(value, 10, 64); err == nil && parsed > since {
			since = parsed
		}
	}
	response.Header().Set("Content-Type", "text/event-stream")
	response.Header().Set("Cache-Control", "no-cache")
	response.Header().Set("Connection", "keep-alive")
	response.WriteHeader(http.StatusOK)
	flusher.Flush()
	events, unsubscribe := b.registry.subscribe(since)
	defer unsubscribe()
	keepAlive := time.NewTicker(45 * time.Second)
	defer keepAlive.Stop()
	for {
		select {
		case event := <-events:
			encoded, _ := json.Marshal(event)
			_, _ = fmt.Fprintf(response, "id: %d\nevent: bridge\ndata: %s\n\n", event.Sequence, encoded)
			flusher.Flush()
		case <-keepAlive.C:
			_, _ = io.WriteString(response, ": keep-alive\n\n")
			flusher.Flush()
		case <-request.Context().Done():
			return
		}
	}
}

func (b *brokerServer) handleRegistration(response http.ResponseWriter, request *http.Request, body []byte) {
	var input sessionRegistration
	if json.Unmarshal(body, &input) != nil {
		writeError(response, http.StatusBadRequest, "invalid registration")
		return
	}
	if _, err := b.registry.register(input); err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	if err := b.registry.persistSession(input.SessionID, nil); err != nil {
		writeError(response, http.StatusInternalServerError, "cannot preserve conversation metadata")
		return
	}
	if !input.LastActivity.IsZero() {
		b.registry.publish(input.SessionID, bridgeEvent{At: input.LastActivity, Kind: "conversation_created"})
	}
	log.Printf("registered conversation %s for project %q", input.SessionID, input.ProjectName)
	writeJSON(response, http.StatusOK, map[string]any{"registered": true})
}

func (b *brokerServer) handleInternalEvent(response http.ResponseWriter, request *http.Request, body []byte) {
	session, ok := b.registry.session(request.PathValue("session"))
	if !ok {
		writeError(response, http.StatusNotFound, "unknown session")
		return
	}
	var envelope rpcEnvelope
	if json.Unmarshal(body, &envelope) != nil || envelope.Method == "" {
		writeError(response, http.StatusBadRequest, "invalid event")
		return
	}
	session.hub.recordServerMessage(envelope)
	writeJSON(response, http.StatusAccepted, map[string]any{"accepted": true})
}

func (b *brokerServer) handleConnection(response http.ResponseWriter, request *http.Request, body []byte) {
	session, ok := b.registry.session(request.PathValue("session"))
	if !ok {
		writeError(response, http.StatusNotFound, "unknown session")
		return
	}
	var update connectionUpdate
	if json.Unmarshal(body, &update) != nil {
		writeError(response, http.StatusBadRequest, "invalid connection update")
		return
	}
	session.hub.setConnected(update.Connected)
	writeJSON(response, http.StatusOK, map[string]any{"updated": true})
}

func (b *brokerServer) handleCollaborationMode(w http.ResponseWriter, r *http.Request, body []byte) {
	var input struct {
		Mode string `json:"mode"`
	}
	if json.Unmarshal(body, &input) != nil || (input.Mode != "default" && input.Mode != "plan") {
		writeError(w, 400, "invalid collaboration mode")
		return
	}
	id := r.PathValue("session")
	b.registry.mu.RLock()
	session := b.registry.sessions[id]
	available := session != nil && session.console != nil && session.canPrompt && !session.archived
	b.registry.mu.RUnlock()
	if !available {
		writeError(w, 409, "mode Codex indisponible")
		return
	}
	if _, err := b.callSession(id, proxyCommand{Action: "mode", Mode: input.Mode}); err != nil {
		writeError(w, 409, err.Error())
		return
	}
	writeJSON(w, 200, map[string]string{"mode": input.Mode})
}

func (b *brokerServer) handlePrompt(response http.ResponseWriter, request *http.Request, body []byte) {
	id := request.PathValue("session")
	b.registry.mu.RLock()
	session := b.registry.sessions[id]
	if session == nil {
		b.registry.mu.RUnlock()
		writeError(response, http.StatusNotFound, "unknown session")
		return
	}
	archivedConsole := session.archived && session.source == "console"
	shared := session.console != nil && !session.archived
	b.registry.mu.RUnlock()
	var input promptRequest
	if json.Unmarshal(body, &input) != nil || !input.valid() {
		writeError(response, http.StatusBadRequest, "text or an image is required")
		return
	}
	if input.Mode != "" || input.PlanID != "" {
		if !shared || (input.Mode != "plan" && input.Mode != "default") || (input.PlanID != "" && (input.Mode != "default" || len(input.attachments()) != 0)) {
			writeError(response, 409, "mode Codex indisponible")
			return
		}
	}
	if !b.allowWeeklyPrompt(request.Context(), response) {
		return
	}
	images := input.attachments()
	if len(images) > 0 {
		protocolVersion, ok := b.registry.sessionProtocolVersion(id)
		if !ok {
			writeError(response, http.StatusNotFound, "unknown session")
			return
		}
		if protocolVersion < 2 || (len(images) > 1 && protocolVersion < 3) {
			writeError(response, http.StatusConflict, "Reconnectez cette conversation avec la dernière version du Bridge pour activer l’envoi d’images.")
			return
		}
	}
	_, cleanup, err := input.localInput()
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	defer cleanup()
	if archivedConsole {
		if input.ThreadID != "" && input.ThreadID != id {
			writeError(response, http.StatusBadRequest, "instruction destinée à une autre conversation")
			return
		}
		if err := b.resumeArchivedConsole(request.Context(), id); err != nil {
			writeError(response, http.StatusServiceUnavailable, err.Error())
			return
		}
	}
	b.registry.mu.RLock()
	canPrompt := session.canPrompt
	b.registry.mu.RUnlock()
	if !canPrompt {
		writeError(response, http.StatusConflict, "Le contrôle de cette console est indisponible. Connectez-la au serveur partagé Codex puis actualisez.")
		return
	}
	command := proxyCommand{Action: "prompt", Text: strings.TrimSpace(input.Text), ThreadID: input.ThreadID, Mode: input.Mode, PlanID: input.PlanID}
	for _, image := range images {
		b.registry.rememberPreview(promptPreview{id, image.path, image.thumbnail})
		if len(images) == 1 {
			command.ImagePath = image.path // protocol v2
		} else {
			command.ImagePaths = append(command.ImagePaths, image.path)
		}
	}
	result, err := b.callSession(id, command)
	if err != nil {
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	b.registry.recordUserPrompt(id, time.Now().UTC())
	writeJSON(response, http.StatusAccepted, result)
}

func (b *brokerServer) handleRenameSession(response http.ResponseWriter, request *http.Request, body []byte) {
	var input conversationNameUpdate
	if json.Unmarshal(body, &input) != nil {
		writeError(response, http.StatusBadRequest, "invalid name")
		return
	}
	input.Name = strings.TrimSpace(input.Name)
	if len([]rune(input.Name)) > 80 {
		writeError(response, http.StatusBadRequest, "conversation name is too long")
		return
	}
	if err := b.registry.renameSession(request.PathValue("session"), input.Name); err != nil {
		if err.Error() == "unknown session" {
			writeError(response, http.StatusNotFound, err.Error())
		} else {
			writeError(response, http.StatusInternalServerError, err.Error())
		}
		return
	}
	writeJSON(response, http.StatusOK, map[string]any{"name": input.Name})
}

func (b *brokerServer) handleInterrupt(response http.ResponseWriter, request *http.Request, _ []byte) {
	session, ok := b.registry.session(request.PathValue("session"))
	if !ok {
		writeError(response, http.StatusNotFound, "unknown session")
		return
	}
	b.registry.mu.RLock()
	canInterrupt := session.canInterrupt
	b.registry.mu.RUnlock()
	if !canInterrupt {
		writeError(response, http.StatusConflict, "Cette conversation console doit être interrompue depuis son terminal.")
		return
	}
	threadID, turnID, inProgress := session.hub.activeTurn()
	if !inProgress || threadID == "" || turnID == "" {
		writeError(response, http.StatusConflict, "there is no active turn")
		return
	}
	if _, err := b.callSession(session.id, proxyCommand{Action: "interrupt", ThreadID: threadID, TurnID: turnID}); err != nil {
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	writeJSON(response, http.StatusAccepted, map[string]any{"interrupted": true})
}

func (b *brokerServer) handleCloseSession(response http.ResponseWriter, request *http.Request, _ []byte) {
	sessionID := request.PathValue("session")
	if _, ok := b.registry.session(sessionID); !ok {
		writeError(response, http.StatusNotFound, "unknown session")
		return
	}
	_, callbackErr := b.callSession(sessionID, proxyCommand{Action: "close"})
	if _, ok := b.registry.closeSession(sessionID); !ok {
		writeError(response, http.StatusConflict, "session was already closed")
		return
	}
	if callbackErr != nil {
		log.Printf("closed conversation %s while its callback was unavailable: %v", sessionID, callbackErr)
	}
	writeJSON(response, http.StatusOK, map[string]any{
		"closed":   true,
		"detached": callbackErr == nil,
	})
}

func (b *brokerServer) handleApproval(response http.ResponseWriter, request *http.Request, body []byte) {
	session, ok := b.registry.session(request.PathValue("session"))
	if !ok {
		writeError(response, http.StatusNotFound, "unknown session")
		return
	}
	b.registry.mu.RLock()
	canApprove := session.canApprove
	b.registry.mu.RUnlock()
	if !canApprove {
		writeError(response, http.StatusConflict, "Cette autorisation doit être traitée depuis le terminal Codex.")
		return
	}
	var input approvalRequest
	if json.Unmarshal(body, &input) != nil || !input.BiometricVerified {
		writeError(response, http.StatusBadRequest, "valid biometric approval is required")
		return
	}
	pending, ok := session.hub.getApproval(request.PathValue("approval"))
	if !ok {
		writeError(response, http.StatusConflict, "approval is no longer pending")
		return
	}
	result, err := approvalResult(pending, input)
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	pending, ok = session.hub.takeApproval(pending.ID)
	if !ok {
		writeError(response, http.StatusConflict, "approval was already resolved")
		return
	}
	encodedResult, _ := json.Marshal(result)
	if _, err := b.callSession(session.id, proxyCommand{Action: "approval", RPCID: pending.RPCID, Result: encodedResult}); err != nil {
		session.hub.restoreApproval(pending)
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	session.hub.publish(approvalResolvedEvent(pending, encodedResult))
	writeJSON(response, http.StatusOK, map[string]any{"resolved": true})
}

func approvalResult(pending approval, input approvalRequest) (any, error) {
	switch pending.Method {
	case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
		if !validDecision(input.Decision) {
			return nil, errors.New("unsupported decision")
		}
		return map[string]any{"decision": input.Decision}, nil
	case "item/tool/requestUserInput", "tool/requestUserInput":
		answers := make(map[string]any, len(input.Answers))
		for id, values := range input.Answers {
			answers[id] = map[string]any{"answers": values}
		}
		return map[string]any{"answers": answers}, nil
	case "item/permissions/requestApproval":
		permissions := input.Permissions
		if permissions == nil {
			permissions = map[string]any{}
		}
		scope := input.Scope
		if scope != "session" {
			scope = "turn"
		}
		return map[string]any{"permissions": permissions, "scope": scope}, nil
	default:
		return nil, errors.New("unsupported approval type")
	}
}

func (b *brokerServer) callSession(sessionID string, command proxyCommand) (json.RawMessage, error) {
	session, ok := b.registry.session(sessionID)
	if !ok {
		return nil, errors.New("unknown session")
	}
	b.registry.mu.RLock()
	console := session.console
	callbackURL, callbackSecret := session.callbackURL, session.callbackSecret
	b.registry.mu.RUnlock()
	if console != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		return console.execute(ctx, session, command)
	}
	if command.Mode != "" || command.PlanID != "" {
		return nil, errors.New("mode Codex indisponible")
	}
	if callbackURL == "" {
		return nil, errors.New("session does not accept remote commands")
	}
	body, _ := json.Marshal(command)
	request, err := http.NewRequest(http.MethodPost, callbackURL+"/commands", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	request.Header.Set("Authorization", "Bearer "+callbackSecret)
	request.Header.Set("Content-Type", "application/json")
	response, err := b.client.Do(request)
	if err != nil {
		return nil, fmt.Errorf("session is unavailable: %w", err)
	}
	defer response.Body.Close()
	responseBody, _ := io.ReadAll(io.LimitReader(response.Body, 256*1024))
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return nil, fmt.Errorf("session command failed: %s", strings.TrimSpace(string(responseBody)))
	}
	return json.RawMessage(responseBody), nil
}

type brokerEndpoint func(http.ResponseWriter, *http.Request, []byte)

func (b *brokerServer) requireBearer(next brokerEndpoint) http.HandlerFunc {
	return func(response http.ResponseWriter, request *http.Request) {
		if !b.auth.bearerValid(request) {
			writeError(response, http.StatusUnauthorized, "unauthorized")
			return
		}
		next(response, request, nil)
	}
}

func (b *brokerServer) requireSigned(next brokerEndpoint) http.HandlerFunc {
	return func(response http.ResponseWriter, request *http.Request) {
		body, err := io.ReadAll(http.MaxBytesReader(response, request.Body, maxSignedRequestBody))
		if err != nil {
			writeError(response, http.StatusRequestEntityTooLarge, "request body is too large")
			return
		}
		if err := b.auth.verifySigned(request, body); err != nil {
			writeError(response, http.StatusUnauthorized, err.Error())
			return
		}
		// Do not let a prompt slip between the last idle check and a
		// daemon restart. Read-only operations stay available.
		path := request.URL.Path
		if u := b.updates; u != nil && (path == "/api/v2/sessions" || path == "/api/v2/history/resume" || path == "/api/v2/restart" || strings.HasSuffix(path, "/prompts") || strings.HasSuffix(path, "/terminals") || strings.HasSuffix(path, "/input") || strings.Contains(path, "/approvals/")) {
			if !u.gate.TryRLock() {
				writeError(response, http.StatusServiceUnavailable, "Codex server update in progress")
				return
			}
			defer u.gate.RUnlock()
			u.activity.Add(1)
		}
		next(response, request, body)
	}
}

func (b *brokerServer) requireInternal(next brokerEndpoint) http.HandlerFunc {
	return func(response http.ResponseWriter, request *http.Request) {
		host, _, _ := net.SplitHostPort(request.RemoteAddr)
		if ip := net.ParseIP(host); ip == nil || !ip.IsLoopback() || !b.auth.bearerValid(request) {
			writeError(response, http.StatusUnauthorized, "unauthorized")
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(response, request.Body, 1<<20))
		if err != nil {
			writeError(response, http.StatusRequestEntityTooLarge, "request body is too large")
			return
		}
		next(response, request, body)
	}
}

func runBroker() error {
	token := hostToken()
	if len(token) < 32 {
		return errors.New("CODEX_BRIDGE_TOKEN must contain at least 32 characters")
	}
	externalAddress := envOr("CODEX_BRIDGE_BROKER_ADDR", defaultBrokerAddress)
	if err := validateAddress(externalAddress, false); err != nil {
		return err
	}
	controlAddress := envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)
	controlListener, err := net.Listen("tcp", controlAddress)
	if err != nil {
		return fmt.Errorf("listen on broker control address: %w", err)
	}
	tunnel, err := startEmbeddedTunnel()
	if err != nil {
		_ = controlListener.Close()
		return err
	}
	sleep := newSleepManager(sleepSettingsPath())
	defer sleep.Close()
	broker := newBrokerServer(token, sleep)
	broker.reserve.load(filepath.Join(bridgeConfigDirectory(), "weekly-reserve.json"))
	broker.updates = newCodexUpdates(filepath.Join(bridgeConfigDirectory(), "codex-updates.json"), broker)
	defer broker.terminals.close()
	broker.registry.restoreCatalog(newConversationCatalog(filepath.Join(filepath.Dir(conversationNamesPath()), "conversation-catalog.json")))
	broker.eilik, err = newEilikNotifier(filepath.Join(filepath.Dir(sleepSettingsPath()), "eilik.json"), sleepSettingsPath())
	if err != nil {
		log.Printf("Eilik notifications disabled: %v", err)
	}
	broker.eilik.setApprovalRegistry(broker.registry)
	defer broker.eilik.Close()
	broker.configurePush(newPushManager(pushDevicesPath(), pushCredentialsPath(), sleep.PhoneNotificationsEnabled))
	if status := broker.push.Status(); status.Error != "" {
		log.Printf("Firebase push disabled: %s", status.Error)
	} else if status.Enabled {
		log.Printf("Firebase push enabled for %d device(s)", status.Devices)
	}
	external, err := serveBrokerTunnel(externalAddress, broker.externalHandler(), tunnel)
	if err != nil {
		tunnel.Close()
		_ = controlListener.Close()
		return err
	}
	var externalMu sync.Mutex
	broker.reloadTunnel = func() error {
		externalMu.Lock()
		defer externalMu.Unlock()
		previousConfig := tunnel.config
		_ = external.Close()
		tunnel.Close()

		replacement, replacementErr := startEmbeddedTunnel()
		if replacementErr == nil {
			var replacementServer *http.Server
			replacementServer, replacementErr = serveBrokerTunnel(externalAddress, broker.externalHandler(), replacement)
			if replacementErr == nil {
				tunnel = replacement
				external = replacementServer
				log.Printf("Codex Bridge WireGuard tunnel reloaded with %d phone(s)", len(replacement.config.Peers))
				return nil
			}
			replacement.Close()
		}

		rollback, rollbackErr := startEmbeddedTunnelWithConfig(previousConfig)
		if rollbackErr == nil {
			var rollbackServer *http.Server
			rollbackServer, rollbackErr = serveBrokerTunnel(externalAddress, broker.externalHandler(), rollback)
			if rollbackErr == nil {
				tunnel = rollback
				external = rollbackServer
			} else {
				rollback.Close()
			}
		}
		if rollbackErr != nil {
			return fmt.Errorf("reload WireGuard tunnel: %v; rollback failed: %v", replacementErr, rollbackErr)
		}
		return fmt.Errorf("reload WireGuard tunnel: %w", replacementErr)
	}
	restartRequests := make(chan struct{}, 1)
	broker.restart = func() error {
		select {
		case restartRequests <- struct{}{}:
		default:
		}
		return nil
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if runtime.GOOS == "windows" {
		broker.shutdown = stop
	}
	control := &http.Server{Addr: controlAddress, Handler: broker.internalHandler(), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 75 * time.Second}
	go broker.monitorConsoles(ctx)
	go broker.updates.run(ctx)
	go broker.indexHistory(ctx, true)
	go broker.monitorInactivity(ctx)
	errorsChannel := make(chan error, 1)
	log.Printf("Codex Bridge broker listening on http://%s through embedded WireGuard UDP %d", externalAddress, tunnel.config.ListenPort)
	go func() {
		errorsChannel <- control.Serve(controlListener)
	}()
	restartRequested := false
	select {
	case err := <-errorsChannel:
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			return err
		}
	case <-ctx.Done():
	case <-restartRequests:
		restartRequested = true
	}
	if restartRequested {
		// SSE connections are intentionally long lived. Close them first so they
		// cannot consume the graceful-shutdown deadline needed by the control
		// server that accepted this restart request.
		externalMu.Lock()
		_ = external.Close()
		tunnel.Close()
		externalMu.Unlock()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		_ = control.Shutdown(shutdown)
		cancel()
		return restartBrokerProcess()
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	externalMu.Lock()
	_ = external.Shutdown(shutdown)
	tunnel.Close()
	externalMu.Unlock()
	_ = control.Shutdown(shutdown)
	return nil
}

func serveBrokerTunnel(address string, handler http.Handler, tunnel *embeddedTunnel) (*http.Server, error) {
	listener, err := tunnel.ListenTCP(address)
	if err != nil {
		return nil, fmt.Errorf("listen inside embedded WireGuard network: %w", err)
	}
	server := &http.Server{Addr: address, Handler: handler, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 75 * time.Second}
	go func() {
		if err := server.Serve(listener); err != nil && !errors.Is(err, http.ErrServerClosed) && !errors.Is(err, net.ErrClosed) {
			log.Printf("embedded WireGuard HTTP server stopped: %v", err)
		}
	}()
	return server, nil
}

var errBrokerRestartRequested = errors.New("backend restart requested")

func restartBrokerProcess() error {
	// On Ubuntu, systemd remains the supervisor and restarts the failed unit.
	if runtime.GOOS == "windows" || os.Getenv("INVOCATION_ID") != "" || os.Getenv("JOURNAL_STREAM") != "" {
		return errBrokerRestartRequested
	}
	executable, err := os.Executable()
	if err != nil {
		return fmt.Errorf("locate backend executable: %w", err)
	}
	// Replace this process in place. Forking and exiting leaves an orphan
	// listening on the control port while launchd's KeepAlive starts a rival.
	return syscall.Exec(executable, []string{executable, "broker"}, os.Environ())
}

func secureEqual(left, right string) bool {
	return len(left) == len(right) && subtle.ConstantTimeCompare([]byte(left), []byte(right)) == 1
}
