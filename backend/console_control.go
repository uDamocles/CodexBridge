package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"log"
	"net"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/websocket"
)

// A peer of the existing daemon, never a second executor of a saved thread.
// Only loaded interactive threads are joined; no policy overrides are sent.
type consoleConnection struct {
	weekly      weeklyMeter
	socketPath  string
	registry    *brokerRegistry
	ws          *websocket.Conn
	rpc         *proxy
	done        chan struct{}
	mu          sync.Mutex
	joined      map[string]bool
	operationMu sync.Mutex
}

type consoleThread struct {
	UpdatedAt            int64           `json:"updatedAt"`
	Model                string          `json:"model"`
	ReasoningEffort      string          `json:"reasoningEffort"`
	ID                   string          `json:"id"`
	CWD                  string          `json:"cwd"`
	Name                 string          `json:"name"`
	Source               json.RawMessage `json:"source"`
	CanAcceptDirectInput *bool           `json:"canAcceptDirectInput"`
	Status               struct {
		Type string `json:"type"`
	} `json:"status"`
	Turns []consoleTurn `json:"turns"`
}

type consoleHistoryItem struct {
	TurnID    string         `json:"turnId"`
	Started   int64          `json:"startedAtMs"`
	Completed int64          `json:"completedAtMs"`
	Item      map[string]any `json:"item"`
}

type consoleTurn struct {
	ItemsView string `json:"itemsView"`
	history   []consoleHistoryItem
	StartedAt *int64           `json:"startedAt"`
	ID        string           `json:"id"`
	Status    string           `json:"status"`
	Items     []map[string]any `json:"items"`
}

func consoleSocketPath() string {
	if path := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONSOLE_SOCKET")); path != "" {
		return path
	}
	return filepath.Join(codexHomeDir(), "app-server-control", "app-server-control.sock")
}

func codexHomeDir() string {
	if home := strings.TrimSpace(os.Getenv("CODEX_HOME")); home != "" {
		return home
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return filepath.Join(home, ".codex")
}

// Thread updatedAt also changes on settings updates and reconnects. Inspect
// only the tail of local histories that belong to known Bridge sessions.
func consoleHistoryActivity(wanted map[string]bool) map[string]time.Time {
	result := make(map[string]time.Time)
	home := codexHomeDir()
	if len(wanted) == 0 || home == "" {
		return result
	}
	root, err := os.OpenRoot(filepath.Join(home, "sessions"))
	if err != nil {
		return result
	}
	defer root.Close()
	paths, _ := fs.Glob(root.FS(), "*/*/*/rollout-*.jsonl")
	const prefix = "rollout-2006-01-02T15-04-05-"
	for _, path := range paths {
		base := strings.TrimSuffix(filepath.Base(path), ".jsonl")
		if len(base) <= len(prefix) {
			continue
		}
		id := base[len(prefix):]
		if !wanted[id] {
			continue
		}
		at := lastConsoleActivity(root, filepath.FromSlash(path))
		if at.After(result[id]) || at.IsZero() {
			result[id] = at
		}
	}
	return result
}

// Bound reads even for multi-gigabyte threads. Zero means the history exists
// but could not be verified, so defer automatic archiving to a later check.
func lastConsoleActivity(root *os.Root, path string) time.Time {
	info, err := root.Stat(path)
	if err != nil || !info.Mode().IsRegular() {
		return time.Time{}
	}
	file, err := root.Open(path)
	if err != nil {
		return time.Time{}
	}
	defer file.Close()
	size := min(info.Size(), 512<<10)
	tail := make([]byte, size)
	if _, err := file.ReadAt(tail, info.Size()-size); err != nil {
		return time.Time{}
	}
	for len(tail) > 0 {
		i := bytes.LastIndexByte(tail, '\n')
		if i < 0 && size != info.Size() {
			break // Partial first line.
		}
		line := bytes.TrimSpace(tail[i+1:])
		tail = tail[:max(0, i)]
		if len(line) == 0 {
			continue
		}
		var e struct {
			At      time.Time `json:"timestamp"`
			Type    string
			Payload struct{ Type, Role string }
		}
		if json.Unmarshal(line, &e) != nil {
			return time.Time{}
		}
		switch e.Type {
		case "session_meta":
			// A conversation that has never received a prompt ages from creation.
			return e.At.UTC()
		case "event_msg":
			switch e.Payload.Type {
			case "task_started", "task_complete", "turn_aborted", "user_message", "agent_message":
				return e.At.UTC()
			}
		case "response_item":
			switch e.Payload.Type {
			case "message":
				if e.Payload.Role == "user" || e.Payload.Role == "assistant" {
					return e.At.UTC()
				}
			case "function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output":
				return e.At.UTC()
			}
		}
	}
	return time.Time{}
}

func connectConsole(ctx context.Context, registry *brokerRegistry, path string) (*consoleConnection, error) {
	transport, err := (&net.Dialer{Timeout: 3 * time.Second}).DialContext(ctx, "unix", path)
	if err != nil {
		return nil, err
	}
	_ = transport.SetDeadline(time.Now().Add(3 * time.Second))
	cfg, _ := websocket.NewConfig("ws://localhost/", "http://localhost/")
	ws, err := websocket.NewClient(cfg, transport)
	if err != nil {
		_ = transport.Close()
		return nil, err
	}
	_ = transport.SetDeadline(time.Time{})
	ws.MaxPayloadBytes = 16 * 1024 * 1024
	c := &consoleConnection{weekly: weeklyMeter{refresh: make(chan struct{}, 1)}, socketPath: path, registry: registry, ws: ws, rpc: newProxy(nil), done: make(chan struct{}), joined: make(map[string]bool)}
	c.rpc.childIn = consoleSocketWriter{ws}
	go c.read()
	_, err = c.rpc.call(ctx, "initialize", map[string]any{
		"clientInfo":   map[string]any{"name": "codex_bridge", "version": "1.0.0"},
		"capabilities": map[string]any{"experimentalApi": true},
	})
	if err == nil {
		err = c.rpc.writeLine([]byte(`{"method":"initialized"}`))
	}
	if err != nil {
		_ = ws.Close()
		return nil, err
	}
	registry.mu.Lock()
	registry.console = c
	registry.mu.Unlock()
	return c, nil
}

type consoleSocketWriter struct{ ws *websocket.Conn }

func (w consoleSocketWriter) Write(value []byte) (int, error) {
	err := websocket.Message.Send(w.ws, strings.TrimSuffix(string(value), "\n"))
	return len(value), err
}
func (w consoleSocketWriter) Close() error { return w.ws.Close() }

func (c *consoleConnection) read() {
	defer close(c.done)
	defer c.disconnect()
	for {
		var envelope rpcEnvelope
		if err := websocket.JSON.Receive(c.ws, &envelope); err != nil {
			return
		}
		if envelope.Method == "" {
			c.rpc.resolveInjected(envelope)
			continue
		}
		if envelope.Method == "account/updated" || envelope.Method == "account/rateLimits/updated" {
			c.updateWeeklyLimit(envelope)
			continue
		}
		params := decodeObject(envelope.Params)
		threadID := stringValue(params, "threadId")
		if threadID == "" && envelope.Method == "thread/started" {
			thread, _ := params["thread"].(map[string]any)
			threadID = stringValue(thread, "id")
		}
		c.registry.mu.RLock()
		session := c.registry.sessions[threadID]
		owned := session != nil && session.console == c
		knownConsole := session != nil && session.source == "console" && (owned || c.registry.console == c)
		c.registry.mu.RUnlock()
		if knownConsole {
			switch envelope.Method {
			case "thread/archived", "thread/unarchived":
				archived := envelope.Method == "thread/archived"
				c.registry.catalogMu.Lock()
				c.registry.mu.Lock()
				changed := session.nativeArchived != archived
				session.nativeArchived = archived
				c.registry.mu.Unlock()
				// Ignore echoes of our own restore until the prompt is accepted.
				if changed {
					if err := c.registry.persistClassificationLocked(threadID, &archived, nil); err != nil {
						c.registry.mu.Lock()
						session.nativeArchived = !archived
						c.registry.mu.Unlock()
						log.Printf("sync native archive: %v", err)
					}
				}
				c.registry.catalogMu.Unlock()
				continue
			case "thread/name/updated":
				name := stringValue(params, "threadName")
				c.registry.mu.Lock()
				session.automaticName = name
				c.registry.mu.Unlock()
				_ = c.registry.renameSession(threadID, name)
				_ = c.registry.persistSession(threadID, nil)
				continue
			case "thread/deleted":
				_, _ = c.registry.closeSession(threadID)
				continue
			}
		}
		if owned {
			session.hub.recordServerMessage(envelope)
		}
	}
}

func (c *consoleConnection) disconnect() {
	c.setWeeklyLimit(weeklyLimit{}, nil)
	_ = c.ws.Close()
	c.rpc.pendingMu.Lock()
	for key, pending := range c.rpc.pending {
		pending <- rpcResult{Error: json.RawMessage(`{"message":"console disconnected"}`)}
		delete(c.rpc.pending, key)
	}
	c.rpc.pendingMu.Unlock()
	c.registry.mu.Lock()
	if c.registry.console == c {
		c.registry.console = nil
	}
	var hubs []*hub
	for _, session := range c.registry.sessions {
		if session.console == c {
			session.console = nil
			session.canPrompt, session.canInterrupt, session.canApprove = false, false, false
			hubs = append(hubs, session.hub)
		}
	}
	c.registry.mu.Unlock()
	for _, h := range hubs {
		h.restoreApprovals(nil)
		h.setConnected(false)
	}
}

func (b *brokerServer) monitorConsoles(ctx context.Context) {
	for ctx.Err() == nil {
		attempt, cancel := context.WithTimeout(ctx, 5*time.Second)
		c, err := connectConsole(attempt, b.registry, consoleSocketPath())
		cancel()
		if err == nil {
			stop := context.AfterFunc(ctx, func() { _ = c.ws.Close() })
			quotaCtx, stopQuota := context.WithCancel(ctx)
			go c.watchWeeklyLimit(quotaCtx)
			for ctx.Err() == nil {
				poll, cancelPoll := context.WithTimeout(ctx, 15*time.Second)
				err = c.reconcile(poll)
				cancelPoll()
				if err != nil {
					break
				}
				select {
				case <-ctx.Done():
				case <-c.done:
				case <-time.After(3 * time.Second):
					continue
				}
				break
			}
			stopQuota()
			stop()
			_ = c.ws.Close()
			<-c.done
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(3 * time.Second):
		}
	}
}

func (c *consoleConnection) reconcile(ctx context.Context) error {
	c.operationMu.Lock()
	defer c.operationMu.Unlock()
	// A persistent classification alone is not a request to resume an idle thread.
	loaded := make(map[string]bool)
	cursor := ""
	for {
		params := map[string]any{"limit": 100}
		if cursor != "" {
			params["cursor"] = cursor
		}
		raw, err := c.rpc.call(ctx, "thread/loaded/list", params)
		if err != nil {
			return err
		}
		var page struct {
			Data       []string `json:"data"`
			NextCursor string   `json:"nextCursor"`
		}
		if err := json.Unmarshal(raw, &page); err != nil {
			return err
		}
		for _, id := range page.Data {
			loaded[id] = true
			c.mu.Lock()
			joined := c.joined[id]
			c.mu.Unlock()
			if !joined {
				// A vanished, closed, or non-CLI thread is skipped independently.
				_ = c.join(ctx, id)
			} else {
				// Read only compact metadata so /model changes from the console appear
				// without resuming, replaying history or changing the running turn.
				raw, readErr := c.rpc.call(ctx, "thread/read", map[string]any{"threadId": id, "includeTurns": false})
				if readErr == nil {
					var metadata struct {
						Thread consoleThread `json:"thread"`
					}
					if json.Unmarshal(raw, &metadata) == nil && metadata.Thread.ID == id {
						if session, ok := c.registry.session(id); ok {
							session.hub.setModel(metadata.Thread.Model, metadata.Thread.ReasoningEffort)
						}
					}
				}
			}
		}
		cursor = page.NextCursor
		if cursor == "" {
			break
		}
	}
	c.registry.mu.Lock()
	var disconnected []*hub
	for id, session := range c.registry.sessions {
		if session.console == c && !loaded[id] {
			session.console = nil
			session.canPrompt, session.canInterrupt, session.canApprove = false, false, false
			disconnected = append(disconnected, session.hub)
			c.mu.Lock()
			delete(c.joined, id)
			c.mu.Unlock()
		}
	}
	c.registry.mu.Unlock()
	for _, h := range disconnected {
		h.restoreApprovals(nil)
		h.setConnected(false)
	}
	return nil
}

func (c *consoleConnection) join(ctx context.Context, id string) error {
	return c.joinThread(ctx, id, "")
}

func (c *consoleConnection) joinThread(ctx context.Context, id, explicitDir string) error {
	if owner := c.registry.liveOwner(id); owner != "" && owner != id {
		return nil
	}
	c.registry.mu.RLock()
	_, closed := c.registry.closed[id]
	archived := c.registry.sessions[id] != nil && c.registry.sessions[id].nativeArchived
	c.registry.mu.RUnlock()
	if closed || archived {
		return nil
	}
	raw, err := c.rpc.call(ctx, "thread/read", map[string]any{"threadId": id, "includeTurns": false})
	if err != nil {
		return err
	}
	var result struct {
		CollaborationMode struct {
			Mode string `json:"mode"`
		} `json:"collaborationMode"`
		Model            string        `json:"model"`
		ReasoningEffort  string        `json:"reasoningEffort"`
		Thread           consoleThread `json:"thread"`
		InitialTurnsPage struct {
			Data []consoleTurn `json:"data"`
		} `json:"initialTurnsPage"`
	}
	if err := json.Unmarshal(raw, &result); err != nil {
		return err
	}
	thread := result.Thread
	c.registry.mu.RLock()
	existing := c.registry.sessions[id]
	managed := existing != nil && existing.managed
	c.registry.mu.RUnlock()
	// Resuming an IDE-created conversation in a terminal retains source=vscode.
	if thread.ID != id || (thread.CanAcceptDirectInput != nil && !*thread.CanAcceptDirectInput) {
		return nil
	}
	if explicitDir != "" {
		real, e := canonicalFolder(thread.CWD)
		if e != nil || real != explicitDir {
			return errors.New("thread directory changed")
		}
	} else if !managed && ((string(thread.Source) != `"cli"` && string(thread.Source) != `"vscode"`) || thread.Status.Type == "notLoaded") {
		return nil
	}
	if owner := c.registry.liveOwner(id); owner != "" && owner != id {
		return nil
	}
	cfg, err := consoleProjectConfig(thread.CWD)
	if err != nil {
		return err
	}
	session, existed := c.registry.session(id)
	if !existed {
		var lastActivity time.Time
		if thread.UpdatedAt > 0 {
			lastActivity = time.Unix(thread.UpdatedAt, 0).UTC()
		}
		session, err = c.registry.register(sessionRegistration{
			SessionID: id, Source: "console", LastActivity: lastActivity, ProjectID: cfg.ProjectID,
			ProjectName: cfg.ProjectName, ProjectDirectory: cfg.ProjectDirectory, ProtocolVersion: 3,
			HasState: true, ThreadID: id,
		})
		if err != nil {
			return err
		}
	}
	// Route replayed pending requests before waiting for the resume response.
	c.registry.mu.Lock()
	session.console = c
	session.cfg.RealCodexBinary = cfg.RealCodexBinary
	c.registry.mu.Unlock()
	joined := false
	defer func() {
		if !joined {
			c.registry.mu.Lock()
			if session.console == c {
				session.console = nil
				session.canPrompt, session.canInterrupt, session.canApprove = false, false, false
				if !existed && c.registry.sessions[id] == session {
					delete(c.registry.sessions, id)
				}
			}
			c.registry.mu.Unlock()
			session.hub.setConnected(false)
		}
	}()
	session.hub.mu.RLock()
	beforeResume := session.hub.sequence
	session.hub.mu.RUnlock()
	raw, err = c.rpc.call(ctx, "thread/resume", map[string]any{
		"threadId": id, "excludeTurns": true,
		// Full tool output from long histories can exceed the shared socket's
		// frame limit and disconnect every joined conversation. Bootstrap a
		// compact tail; subsequent live events still carry their full detail.
		"initialTurnsPage": map[string]any{"limit": 5, "sortDirection": "desc", "itemsView": "summary"},
	})
	if err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &result); err != nil {
		return err
	}
	turns := result.InitialTurnsPage.Data
	if len(turns) == 0 {
		turns = result.Thread.Turns
	}
	session.hub.setCollaborationMode(result.CollaborationMode.Mode, "")
	c.loadRecentHistory(ctx, id, turns)
	session.hub.hydrateConsole(result.Thread, turns, beforeResume)
	if result.Thread.Model != "" {
		session.hub.setModel(result.Thread.Model, result.Thread.ReasoningEffort)
	} else {
		session.hub.setModel(result.Model, result.ReasoningEffort)
	}
	c.registry.setAutomaticSessionName(id, result.Thread.Name)
	c.registry.mu.Lock()
	session.canPrompt, session.canInterrupt, session.canApprove = true, true, true
	if explicitDir != "" {
		session.managed = true
	}
	c.registry.mu.Unlock()
	session.hub.setConnected(true)
	c.mu.Lock()
	c.joined[id] = true
	c.mu.Unlock()
	joined = true
	return nil
}

// A summary can contain just the first prompt of an entire active turn.
// Page saved items on an independent socket: even an oversized page must
// never disconnect the live subscriptions or interrupt another session.
func (c *consoleConnection) loadRecentHistory(ctx context.Context, id string, turns []consoleTurn) {
	if len(turns) == 0 || turns[0].ItemsView != "summary" {
		return
	}
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	reader, err := connectConsole(ctx, newBrokerRegistry(), c.socketPath)
	if err != nil {
		return
	}
	defer reader.ws.Close()
	budget := 512 << 10
	for i := range turns {
		if turns[i].ItemsView != "summary" || turns[i].ID == "" {
			continue
		}
		pages := 2
		if i == 0 {
			pages = 16
		}
		reader.readTurnHistory(ctx, id, &turns[i], pages, &budget)
		if ctx.Err() != nil || budget <= 0 {
			return
		}
	}
}

func (c *consoleConnection) readTurnHistory(ctx context.Context, threadID string, turn *consoleTurn, pages int, budget *int) {
	params := map[string]any{"threadId": threadID, "turnId": turn.ID, "sortDirection": "desc", "limit": 16}
	for range pages {
		raw, err := c.rpc.call(ctx, "thread/items/list", params)
		if err != nil {
			break
		}
		var page struct {
			Data []consoleHistoryItem `json:"data"`
			Next string               `json:"nextCursor"`
		}
		if json.Unmarshal(raw, &page) != nil || len(page.Data) == 0 {
			break
		}
		for _, entry := range page.Data {
			if entry.TurnID != turn.ID || stringValue(entry.Item, "id") == "" {
				continue
			}
			// Only replay public timeline items. Reserve space for the actual
			// conversation even if a command has thousands of lines of output.
			kind := stringValue(entry.Item, "type")
			size := len(mustJSON(entry.Item))
			switch kind {
			case "userMessage", "agentMessage", "contextCompaction", "plan":
			case "commandExecution", "fileChange", "imageView", "webSearch":
				if size > 16384 || *budget < 256<<10 {
					continue
				}
			default:
				continue
			}
			if size > *budget {
				continue
			}
			*budget -= size
			turn.history = append(turn.history, entry)
		}
		if page.Next == "" || params["cursor"] == page.Next {
			break
		}
		params["cursor"] = page.Next
	}
	slices.Reverse(turn.history)
}

func (turn consoleTurn) replayItems() []consoleHistoryItem {
	// Keep the summary's initial prompt when it predates the oldest page.
	var initial, final []consoleHistoryItem
	for _, item := range turn.Items {
		id := stringValue(item, "id")
		if slices.ContainsFunc(turn.history, func(e consoleHistoryItem) bool { return stringValue(e.Item, "id") == id }) {
			continue
		}
		entry := consoleHistoryItem{TurnID: turn.ID, Item: item}
		if stringValue(item, "type") == "userMessage" || len(turn.history) == 0 {
			initial = append(initial, entry)
		} else {
			final = append(final, entry)
		}
	}
	return append(append(initial, turn.history...), final...)
}

func (h *hub) hydrateConsole(thread consoleThread, turns []consoleTurn, beforeResume int64) {
	h.mu.Lock()
	seen := make(map[string]bool)
	liveState := false
	for _, event := range h.events {
		if event.Sequence > beforeResume && (event.Method == "turn/started" || event.Method == "turn/completed") {
			liveState = true
		}
		if event.Method == "item/completed" {
			seen[event.ItemID] = true
		}
	}
	if !liveState {
		h.threadID = thread.ID
		h.turnStateKnown = true
		h.turnInProgress = thread.Status.Type == "active"
		h.turnStartedAt = time.Time{}
		h.turnID = ""
		h.planID, h.candidatePlanID = "", ""
		if len(turns) > 0 {
			h.turnID = turns[0].ID
			if turns[0].Status == "completed" && !h.turnInProgress {
				for _, entry := range turns[0].replayItems() {
					if entry.Item["type"] == "plan" && strings.TrimSpace(stringValue(entry.Item, "text")) != "" {
						h.planID = stringValue(entry.Item, "id")
					}
				}
			}
			if h.turnInProgress && turns[0].StartedAt != nil {
				h.turnStartedAt = time.Unix(*turns[0].StartedAt, 0).UTC()
			}
		}
	}
	h.mu.Unlock()
	// History is displayed normally but must never retrigger push or robot notices.
	for i := len(turns) - 1; i >= 0; i-- {
		for _, saved := range turns[i].replayItems() {
			item := saved.Item
			id := stringValue(item, "id")
			if id == "" || seen[id] {
				continue
			}
			seen[id] = true
			params := map[string]any{"threadId": thread.ID, "turnId": turns[i].ID, "item": item}
			var at time.Time
			switch {
			case saved.Started > 0:
				at = time.UnixMilli(saved.Started).UTC()
			case saved.Completed > 0:
				at = time.UnixMilli(saved.Completed).UTC()
			case turns[i].StartedAt != nil:
				at = time.Unix(*turns[i].StartedAt, 0).UTC()
			}
			method := "item/completed"
			if turns[i].Status == "inProgress" && (item["status"] == "inProgress" || (item["type"] == "contextCompaction" && saved.Started > 0 && saved.Completed == 0)) {
				method = "item/started"
			}
			h.publish(bridgeEvent{At: at, Kind: "item", Method: method, ThreadID: thread.ID,
				TurnID: turns[i].ID, ItemID: id, Text: itemEventText(item), Data: mustJSON(params), Replayed: true})
		}
	}
}

func (c *consoleConnection) execute(ctx context.Context, session *brokerSession, command proxyCommand) (json.RawMessage, error) {
	if command.ThreadID != "" && command.ThreadID != session.id {
		return nil, errors.New("instruction destinée à une autre conversation")
	}
	if command.Action == "close" {
		// Detach only this mobile view. The daemon and terminal keep running.
		return json.RawMessage(`{"closed":true}`), nil
	}
	select {
	case <-c.done:
		return nil, errors.New("console déconnectée")
	default:
	}
	client := &brokerClient{proxy: c.rpc, hub: session.hub}
	command.ThreadID = session.id
	if command.Action == "interrupt" {
		_, turnID, inProgress := session.hub.activeTurn()
		if !inProgress || turnID == "" {
			return nil, fmt.Errorf("aucun tour actif dans cette console")
		}
		command.TurnID = turnID
	}
	if command.Action == "mode" || command.Action == "prompt" {
		session.hub.promptMu.Lock()
		defer session.hub.promptMu.Unlock()
	}
	if command.Action == "mode" {
		mode, err := session.hub.modeSettings(command.Mode)
		if err != nil {
			return nil, err
		}
		result, err := c.rpc.call(ctx, "thread/settings/update", map[string]any{"threadId": session.id, "collaborationMode": mode})
		if err == nil {
			session.hub.setCollaborationMode(command.Mode, "")
		}
		return result, err
	}
	return client.executeCommand(ctx, command)
}
