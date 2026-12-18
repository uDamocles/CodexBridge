package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Eilik receives only action names; prompts, commands and project data stay here.
type eilikConfig struct {
	Enabled           bool   `json:"enabled"`
	URL               string `json:"url"`
	TokenFile         string `json:"token_file,omitempty"`
	RespectSilentMode bool   `json:"respect_silent_mode"`
}
type eilikNotice struct {
	Action, Key, SessionID, ApprovalID string
	NotBefore                          time.Time
}
type eilikNotifier struct {
	config          eilikConfig
	settingsPath    string
	client          *http.Client
	queue           chan eilikNotice
	ctx             context.Context
	cancel          context.CancelFunc
	finished        chan struct{}
	mu              sync.Mutex
	seen            map[string]time.Time
	approvalPending func(string, string) bool
}

func newEilikNotifier(path, settingsPath string) (*eilikNotifier, error) {
	raw, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	cfg := eilikConfig{URL: "http://127.0.0.1:8765", RespectSilentMode: true}
	if err = json.Unmarshal(raw, &cfg); err != nil {
		return nil, err
	}
	if !cfg.Enabled {
		return nil, nil
	}
	u, err := url.Parse(cfg.URL)
	if err != nil {
		return nil, err
	}
	host := u.Hostname()
	ip := net.ParseIP(host)
	if u.Scheme != "http" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") || (host != "localhost" && (ip == nil || !ip.IsLoopback())) {
		return nil, errors.New("Eilik notifications require a loopback HTTP URL")
	}
	cfg.URL = strings.TrimRight(cfg.URL, "/")
	ctx, cancel := context.WithCancel(context.Background())
	n := &eilikNotifier{config: cfg, settingsPath: settingsPath, client: &http.Client{Timeout: 2 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}, queue: make(chan eilikNotice, 128), ctx: ctx, cancel: cancel, finished: make(chan struct{}), seen: make(map[string]time.Time)}
	go n.run()
	return n, nil
}
func (n *eilikNotifier) Close() {
	if n == nil {
		return
	}
	n.cancel()
	<-n.finished
}
func eilikNoticeForEvent(event bridgeEvent) (eilikNotice, bool) {
	notice := eilikNotice{}
	switch {
	case event.Kind == "turn_completed":
		var data struct {
			Turn struct{ ID, Status string } `json:"turn"`
		}
		if json.Unmarshal(event.Data, &data) != nil || data.Turn.Status != "completed" {
			return notice, false
		}
		notice.Action = "done"
		turn := event.TurnID
		if turn == "" {
			turn = data.Turn.ID
		}
		notice.Key = event.SessionID + "/done/" + turn
		if turn == "" {
			notice.Key += fmt.Sprintf("/%d", event.Sequence)
		}
	case event.Kind == "approval":
		var pending approval
		if json.Unmarshal(event.Data, &pending) != nil || !eilikNeedsResponse(pending) {
			return notice, false
		}
		if pending.ID == "" || event.SessionID == "" || isEilikNotificationCommand(pending.Command) {
			return notice, false
		}
		notice.Action = "question"
		notice.Key = event.SessionID + "/question/" + pending.ID
		notice.SessionID, notice.ApprovalID = event.SessionID, pending.ID
		notice.NotBefore = time.Now().Add(750 * time.Millisecond)
	case event.Method == "item/started" || event.Method == "item/completed":
		var data struct {
			Item struct {
				ID, Type string
				Content  json.RawMessage
			} `json:"item"`
		}
		if json.Unmarshal(event.Data, &data) != nil || data.Item.Type != "userMessage" || data.Item.ID == "" || event.SessionID == "" {
			return notice, false
		}
		var text string
		var inputs []json.RawMessage
		if (json.Unmarshal(data.Item.Content, &text) != nil || strings.TrimSpace(text) == "") && (json.Unmarshal(data.Item.Content, &inputs) != nil || len(inputs) == 0) {
			return notice, false
		}
		notice.Action = "military_salute"
		notice.Key = event.SessionID + "/salute/" + data.Item.ID
	default:
		return notice, false
	}
	return notice, true
}
func eilikNeedsResponse(pending approval) bool {
	if strings.HasSuffix(pending.Method, "/requestApproval") {
		return true
	}
	if pending.Method != "item/tool/requestUserInput" && pending.Method != "tool/requestUserInput" {
		return false
	}
	var questions []struct {
		Question string `json:"question"`
	}
	if json.Unmarshal(pending.Questions, &questions) != nil {
		return false
	}
	for _, question := range questions {
		if strings.TrimSpace(question.Question) != "" {
			return true
		}
	}
	return false
}
func isEilikNotificationCommand(command string) bool {
	return strings.Contains(command, "codex-mobile-bridge") && strings.Contains(command, "notify-eilik")
}
func (n *eilikNotifier) setApprovalRegistry(registry *brokerRegistry) {
	if n == nil {
		return
	}
	n.approvalPending = func(sessionID, approvalID string) bool {
		session, ok := registry.session(sessionID)
		if !ok {
			return false
		}
		session.hub.mu.RLock()
		defer session.hub.mu.RUnlock()
		pending, exists := session.hub.approvals[approvalID]
		return exists && session.hub.connected && session.hub.turnInProgress && (pending.TurnID == "" || pending.TurnID == session.hub.turnID)
	}
}
func (n *eilikNotifier) stillNeeded(notice eilikNotice) bool {
	return notice.Action != "question" || (notice.SessionID != "" && notice.ApprovalID != "" && n.approvalPending != nil && n.approvalPending(notice.SessionID, notice.ApprovalID))
}
func (n *eilikNotifier) Enqueue(event bridgeEvent) {
	if n == nil {
		return
	}
	// Some app-server versions include the initial user message in turn/started
	// before its item events. All three paths share the stable message ID.
	if event.Method == "turn/started" {
		var data struct {
			Turn struct{ Items []json.RawMessage } `json:"turn"`
		}
		if json.Unmarshal(event.Data, &data) == nil {
			for _, item := range data.Turn.Items {
				message := event
				message.Method = "item/started"
				message.Data = mustJSON(map[string]any{"item": item})
				if notice, ok := eilikNoticeForEvent(message); ok {
					n.enqueue(notice)
				}
			}
		}
		return
	}
	if notice, ok := eilikNoticeForEvent(event); ok {
		n.enqueue(notice)
	}
}
func (n *eilikNotifier) enqueue(notice eilikNotice) {
	if n == nil || (notice.Action != "done" && notice.Action != "question" && notice.Action != "military_salute") {
		return
	}
	if !n.stillNeeded(notice) {
		return
	}
	n.mu.Lock()
	now := time.Now()
	for key, at := range n.seen {
		if now.Sub(at) > 5*time.Minute {
			delete(n.seen, key)
		}
	}
	if _, exists := n.seen[notice.Key]; exists {
		n.mu.Unlock()
		return
	}
	select {
	case n.queue <- notice:
		n.seen[notice.Key] = now
	default:
		log.Print("Eilik notification skipped: queue full")
	}
	n.mu.Unlock()
}
func (n *eilikNotifier) run() {
	defer close(n.finished)
	for {
		select {
		case <-n.ctx.Done():
			return
		case notice := <-n.queue:
			ctx, cancel := context.WithTimeout(n.ctx, 45*time.Second)
			if err := n.deliverNotice(ctx, notice); err != nil && n.ctx.Err() == nil {
				log.Printf("Eilik notification: %v", err)
			}
			cancel()
		}
	}
}
func (n *eilikNotifier) request(ctx context.Context, method, path string, body any, target any) (int, error) {
	var data []byte
	if body != nil {
		var err error
		data, err = json.Marshal(body)
		if err != nil {
			return 0, err
		}
	}
	request, err := http.NewRequestWithContext(ctx, method, n.config.URL+path, bytes.NewReader(data))
	if err != nil {
		return 0, err
	}
	request.Header.Set("Content-Type", "application/json")
	if n.config.TokenFile != "" {
		token, err := os.ReadFile(n.config.TokenFile)
		if err != nil {
			return 0, err
		}
		request.Header.Set("Authorization", "Bearer "+strings.TrimSpace(string(token)))
	}
	response, err := n.client.Do(request)
	if err != nil {
		return 0, err
	}
	defer response.Body.Close()
	if response.StatusCode >= 200 && response.StatusCode < 300 && target != nil {
		err = json.NewDecoder(io.LimitReader(response.Body, 256*1024)).Decode(target)
	} else {
		_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 4096))
	}
	return response.StatusCode, err
}
func eilikPause(ctx context.Context) error {
	timer := time.NewTimer(200 * time.Millisecond)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}
func (n *eilikNotifier) deliver(ctx context.Context, action string) error {
	return n.deliverNotice(ctx, eilikNotice{Action: action})
}
func (n *eilikNotifier) deliverNotice(ctx context.Context, notice eilikNotice) error {
	action := notice.Action
	if delay := time.Until(notice.NotBefore); delay > 0 {
		timer := time.NewTimer(delay)
		defer timer.Stop()
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-timer.C:
		}
	}
	for {
		if !n.stillNeeded(notice) {
			return nil
		}
		var health struct {
			OK, Busy bool
			Night    struct{ Enabled bool }
			Power    struct{ Known, On, Blocked bool }
		}
		status, err := n.request(ctx, http.MethodGet, "/api/v1/health", nil, &health)
		// An absent server, OFF/unknown power or night mode never launches anything.
		if err != nil || status != http.StatusOK || !health.OK || !health.Power.Known || !health.Power.On || health.Power.Blocked || health.Night.Enabled {
			return nil
		}
		if health.Busy {
			if err = eilikPause(ctx); err != nil {
				return err
			}
			continue
		}
		// Re-read the preference immediately before every action, including toggles.
		preferences, _, preferenceErr := loadSleepPreferences(n.settingsPath)
		if n.config.RespectSilentMode && (preferenceErr != nil || preferences.SilentMode) {
			return nil
		}
		var job struct{ ID string }
		if !n.stillNeeded(notice) {
			return nil
		}
		status, err = n.request(ctx, http.MethodPost, "/api/v1/jobs", map[string]any{"name": "Codex · " + action, "steps": []map[string]any{{"type": "behavior", "name": action}}, "repeat": 1, "cleanup": "disconnect_only"}, &job)
		if err != nil {
			return err
		} // Never retry an uncertain POST: it may be accepted.
		if status == http.StatusConflict {
			if err = eilikPause(ctx); err != nil {
				return err
			}
			continue
		}
		if status != http.StatusAccepted || job.ID == "" {
			return fmt.Errorf("action rejected (HTTP %d)", status)
		}
		for {
			var state struct{ Status string }
			status, err = n.request(ctx, http.MethodGet, "/api/v1/jobs/"+url.PathEscape(job.ID), nil, &state)
			if err != nil {
				return err
			}
			if status != http.StatusOK {
				return fmt.Errorf("job status unavailable (HTTP %d)", status)
			}
			switch state.Status {
			case "completed":
				return nil
			case "failed", "cancelled":
				return fmt.Errorf("action %s", state.Status)
			}
			if err = eilikPause(ctx); err != nil {
				return err
			}
		}
	}
}

// The agent fallback never grants approval and never changes conversation state.
func runEilikNotificationCommand(args []string, output io.Writer) error {
	if len(args) != 1 || (args[0] != "completed" && args[0] != "permission") {
		return errors.New("notify-eilik expects completed or permission")
	}
	if strings.TrimSpace(os.Getenv("CODEX_BRIDGE_PROXY_ACTIVE")) == "1" || strings.EqualFold(os.Getenv("CODEX_BRIDGE_PROXY_ACTIVE"), "true") {
		return nil
	}
	directory := filepath.Dir(sleepSettingsPath())
	token, err := os.ReadFile(filepath.Join(directory, "bridge.token"))
	if err != nil {
		return nil
	}
	sessionID := os.Getenv("CODEX_THREAD_ID")
	body, _ := json.Marshal(map[string]any{"session_id": sessionID, "turn_id": os.Getenv("CODEX_TURN_ID"), "event": args[0]})
	address := envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)
	if err = validateHookControlAddress(address); err != nil {
		return err
	}
	request, err := http.NewRequest(http.MethodPost, "http://"+address+"/internal/v1/eilik", bytes.NewReader(body))
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+strings.TrimSpace(string(token)))
	request.Header.Set("Content-Type", "application/json")
	response, err := consoleHookHTTPClient.Do(request)
	if err != nil {
		return nil
	}
	defer response.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 4096))
	return nil
}
func (b *brokerServer) handleEilikNotice(response http.ResponseWriter, _ *http.Request, body []byte) {
	var input struct {
		SessionID string `json:"session_id"`
		TurnID    string `json:"turn_id"`
		Event     string `json:"event"`
	}
	if json.Unmarshal(body, &input) != nil || (input.Event != "completed" && input.Event != "permission") {
		writeError(response, http.StatusBadRequest, "invalid Eilik event")
		return
	}
	if input.TurnID == "" {
		if session, ok := b.registry.session(input.SessionID); ok {
			_, input.TurnID, _ = session.hub.activeTurn()
		}
	}
	if input.Event == "permission" {
		queued := false
		// PermissionRequest runs before automatic review and hook decisions.
		// Only an actual outstanding client approval can justify a notification.
		if session, ok := b.registry.session(input.SessionID); ok && b.eilik != nil {
			for _, pending := range session.hub.snapshot(0).Approvals {
				if input.TurnID != "" && pending.TurnID != input.TurnID {
					continue
				}
				event := bridgeEvent{Kind: "approval", SessionID: input.SessionID, Data: mustJSON(pending)}
				if notice, ok := eilikNoticeForEvent(event); ok && b.eilik.stillNeeded(notice) {
					b.eilik.enqueue(notice)
					queued = true
				}
			}
		}
		writeJSON(response, http.StatusOK, map[string]any{"queued": queued})
		return
	}
	action := "done"
	key := input.SessionID + "/" + action + "/" + input.TurnID
	if input.TurnID == "" {
		sum := sha256.Sum256(body)
		key += "/" + hex.EncodeToString(sum[:8]) + fmt.Sprintf("/%d", time.Now().UnixNano())
	}
	b.eilik.enqueue(eilikNotice{Action: action, Key: key})
	writeJSON(response, http.StatusOK, map[string]any{"queued": b.eilik != nil})
}

func upsertEilikInstructions(path, binary string) error {
	const start = "<!-- BEGIN CODEX BRIDGE EILIK -->"
	const end = "<!-- END CODEX BRIDGE EILIK -->"
	contents, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	text := string(contents)
	a, z := strings.Index(text, start), strings.Index(text, end)
	if a >= 0 || z >= 0 {
		if a < 0 || z < a {
			return errors.New("incomplete Eilik instruction block")
		}
		text = strings.TrimSpace(text[:a] + text[z+len(end):])
	}
	block := strings.Join([]string{
		start,
		"## Global Eilik notifications",
		"",
		"- When a user submits a new instruction to any connected Codex instance, Codex Bridge triggers Eilik's `military_salute` (Salut militaire) action once per user message, including a follow-up during an active task. Native consoles use the global UserPromptSubmit hook; proxy sessions use live userMessage events. Do not manually repeat the salute already handled by the bridge. Never trigger it for tool activity, session registration or automatic continuation without new user input.",
		"- Across all projects, when the local Eilik server is running and the robot is ON, use its `done` (Terminé) action for a successfully completed task and its `question` (Question) action only for an unresolved authorization that requires the user's response or an actual pending question awaiting the user's answer.",
		"- Codex Bridge automatically dispatches successful completion and approval events for connected sessions. Do not also trigger an action manually for an event already handled by the bridge.",
		"- Never notify speculatively before an escalation or from PermissionRequest: hooks and automatic review may resolve it without asking the user. The console PermissionRequest hook is silent. `" + binary + " notify-eilik permission` only relays an actual pending approval already tracked by the bridge; without one it does nothing. Native consoles with lifecycle hooks alone have no reliable post-review human-approval signal, so keep them silent rather than inventing a pending prompt.",
		"- Eilik's voice is explicitly exempt from Codex Bridge silentMode by the user's preference. This exception covers Eilik only; computer sound players remain subject to silentMode and project quiet hours. The robot's own night mode always prevents every notification. Never start the Eilik server, power on the robot, exit night mode, interrupt an active user action or change idle preferences merely to send a notification.",
		"- Pending requestUserInput questions, including clarifications, also trigger Question while they still await the user's answer. Do not notify for ordinary question text, empty requests, resolved requests or automatic authorization reviews. Lifecycle hooks alone do not expose native-console pending questions reliably: require an actual pending request in the bridge. Failed or interrupted tasks do not trigger Terminé.",
		end,
	}, "\n")
	return writePrivateFile(path, []byte(strings.TrimRight(text, "\n")+"\n\n"+block+"\n"))
}
