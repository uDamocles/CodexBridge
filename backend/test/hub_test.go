package main

import (
	"bytes"
	"encoding/json"
	"io"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type testWriteCloser struct{ io.Writer }

func (testWriteCloser) Close() error { return nil }

func TestHubTracksApprovalAndCompletion(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One", ProjectDirectory: "/tmp/one"})
	h.recordServerMessage(rpcEnvelope{
		ID:     json.RawMessage("42"),
		Method: "item/commandExecution/requestApproval",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"item-1","command":["go","test","./..."],"reason":"run tests"}`),
	})

	snapshot := h.snapshot(0)
	if len(snapshot.Approvals) != 1 {
		t.Fatalf("expected one approval, got %d", len(snapshot.Approvals))
	}
	if !strings.Contains(snapshot.Approvals[0].Command, "go test") {
		t.Fatalf("unexpected command: %q", snapshot.Approvals[0].Command)
	}
	if _, ok := h.takeApproval(snapshot.Approvals[0].ID); !ok {
		t.Fatal("expected approval to be removable")
	}
	if len(h.snapshot(0).Approvals) != 0 {
		t.Fatal("expected approval to be resolved")
	}
}

func TestHubRecoversAnActiveTurnFromPostRestartActivity(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One", ProjectDirectory: "/tmp/one"})
	h.recordServerMessage(rpcEnvelope{
		Method: "item/commandExecution/outputDelta",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","delta":"running"}`),
	})
	if _, _, active := h.activeTurn(); !active {
		t.Fatal("turn-scoped activity should recover the active state")
	}
	h.recordServerMessage(rpcEnvelope{
		Method: "turn/completed",
		Params: json.RawMessage(`{"threadId":"thread-1","turn":{"id":"turn-1","status":"completed"}}`),
	})
	if _, _, active := h.activeTurn(); active {
		t.Fatal("turn/completed should remain authoritative")
	}
}

func TestHubEnrichesFileChangeApprovalFromRelatedItem(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One", ProjectDirectory: "/workspace/one"})
	h.recordServerMessage(rpcEnvelope{
		Method: "item/started",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","item":{"id":"files-1","type":"fileChange","status":"inProgress","changes":[{"path":"frontend/lib/app.dart","kind":"update","diff":"@@ -1 +1 @@\n-old\n+new"},{"path":"README.md","kind":"add","diff":"+instructions"}]}}`),
	})
	h.recordServerMessage(rpcEnvelope{
		ID:     json.RawMessage("43"),
		Method: "item/fileChange/requestApproval",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"files-1","reason":"Écriture hors du bac à sable","grantRoot":"/workspace/one"}`),
	})

	approvals := h.snapshot(0).Approvals
	if len(approvals) != 1 {
		t.Fatalf("expected one approval, got %d", len(approvals))
	}
	pending := approvals[0]
	if pending.GrantRoot != "/workspace/one" {
		t.Fatalf("unexpected grant root: %q", pending.GrantRoot)
	}
	if len(pending.FileChanges) != 2 {
		t.Fatalf("expected two file changes, got %#v", pending.FileChanges)
	}
	if pending.FileChanges[0].Path != "frontend/lib/app.dart" || pending.FileChanges[0].Kind != "update" || !strings.Contains(pending.FileChanges[0].Diff, "+new") {
		t.Fatalf("unexpected first file change: %#v", pending.FileChanges[0])
	}
}

func TestHubUsesPatchUpdateDetailsForFileApproval(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One"})
	h.recordServerMessage(rpcEnvelope{
		Method: "item/fileChange/patchUpdated",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"files-2","changes":[{"path":"backend/hub.go","kind":"update","diff":"+details"}]}`),
	})
	h.recordServerMessage(rpcEnvelope{
		ID:     json.RawMessage("44"),
		Method: "item/fileChange/requestApproval",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"files-2"}`),
	})

	pending := h.snapshot(0).Approvals[0]
	if len(pending.FileChanges) != 1 || pending.FileChanges[0].Path != "backend/hub.go" {
		t.Fatalf("unexpected patch details: %#v", pending.FileChanges)
	}
}

func TestProxyPublishesApprovalResolvedWhenIntelliJAnswers(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One"})
	h.recordServerMessage(rpcEnvelope{
		ID:     json.RawMessage("42"),
		Method: "item/commandExecution/requestApproval",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"item-1","command":"go test"}`),
	})
	p := newProxy(h)
	p.childIn = testWriteCloser{Writer: io.Discard}
	var mirrored rpcEnvelope
	p.onServerMessage = func(envelope rpcEnvelope) { mirrored = envelope }

	response := strings.NewReader(`{"id":42,"result":{"decision":"accept"}}` + "\n")
	if err := p.forwardClientInput(response); err != nil {
		t.Fatal(err)
	}

	snapshot := h.snapshot(0)
	if len(snapshot.Approvals) != 0 {
		t.Fatal("expected IntelliJ response to clear the pending approval")
	}
	last := snapshot.Events[len(snapshot.Events)-1]
	if last.Kind != "approval_resolved" || last.Text == "" {
		t.Fatalf("unexpected resolution event: %#v", last)
	}
	if mirrored.Method != "serverRequest/resolved" || rawKey(decodeObject(mirrored.Params)["requestId"]) != "42" {
		t.Fatalf("unexpected mirrored event: %#v", mirrored)
	}
}

func TestHubHandlesCodexServerRequestResolved(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One"})
	h.recordServerMessage(rpcEnvelope{
		ID:     json.RawMessage(`"approval-rpc"`),
		Method: "item/fileChange/requestApproval",
		Params: json.RawMessage(`{"threadId":"thread-1","itemId":"item-1"}`),
	})
	h.recordServerMessage(rpcEnvelope{
		Method: "serverRequest/resolved",
		Params: json.RawMessage(`{"requestId":"approval-rpc"}`),
	})

	snapshot := h.snapshot(0)
	if len(snapshot.Approvals) != 0 {
		t.Fatal("expected serverRequest/resolved to clear the approval")
	}
	last := snapshot.Events[len(snapshot.Events)-1]
	if last.Kind != "approval_resolved" || last.Text == "" {
		t.Fatalf("unexpected resolution event: %#v", last)
	}
}

func TestHubSubscriptionCanReplayFullBacklog(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One"})
	for index := 0; index < 300; index++ {
		h.publish(bridgeEvent{Kind: "activity", Text: "event"})
	}

	events, unsubscribe := h.subscribe(0)
	defer unsubscribe()
	for index := 0; index < 300; index++ {
		select {
		case event := <-events:
			if event.Sequence != int64(index+1) {
				t.Fatalf("unexpected sequence: %d", event.Sequence)
			}
		case <-time.After(time.Second):
			t.Fatalf("subscription blocked at event %d", index+1)
		}
	}
}

func TestHubRestoresApprovalAfterDeliveryFailure(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One"})
	h.recordServerMessage(rpcEnvelope{
		ID:     json.RawMessage("42"),
		Method: "item/fileChange/requestApproval",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"item-1"}`),
	})
	pending := h.snapshot(0).Approvals[0]
	taken, ok := h.takeApproval(pending.ID)
	if !ok {
		t.Fatal("expected approval to be claimable")
	}

	h.restoreApproval(taken)
	restored, ok := h.getApproval(pending.ID)
	if !ok || rawKeyFromJSON(restored.RPCID) != "42" {
		t.Fatal("expected approval to be restored with its RPC id")
	}
	if h.shouldDropClientResponse(json.RawMessage("42")) {
		t.Fatal("restored approval must not suppress the local client response")
	}
}

func TestHubPublishesMessageDelta(t *testing.T) {
	h := newHub(config{ProjectID: "one", ProjectName: "One"})
	h.recordServerMessage(rpcEnvelope{
		Method: "item/agentMessage/delta",
		Params: json.RawMessage(`{"threadId":"thread-1","turnId":"turn-1","itemId":"message-1","delta":"bonjour"}`),
	})
	events := h.snapshot(0).Events
	if len(events) != 1 || events[0].Kind != "message_delta" || events[0].Text != "bonjour" {
		t.Fatalf("unexpected events: %#v", events)
	}
}

func TestProxyFindsProjectDirectoryFromThreadStart(t *testing.T) {
	h := newHub(config{})
	var directory string
	p := newProxy(h, func(value string) { directory = value })
	var forwarded bytes.Buffer
	p.childIn = testWriteCloser{Writer: &forwarded}

	input := strings.NewReader(`{"id":7,"method":"thread/start","params":{"cwd":"/workspace/one"}}` + "\n")
	if err := p.forwardClientInput(input); err != nil {
		t.Fatal(err)
	}
	if directory != "/workspace/one" {
		t.Fatalf("unexpected project directory: %q", directory)
	}
	if !strings.Contains(forwarded.String(), `"thread/start"`) {
		t.Fatal("the project detection must not consume the IntelliJ request")
	}
}

func TestProxyFindsProjectDirectoryFromResumeResponse(t *testing.T) {
	h := newHub(config{})
	var directory string
	p := newProxy(h, func(value string) { directory = value })
	p.childIn = testWriteCloser{Writer: io.Discard}

	request := strings.NewReader(`{"id":9,"method":"thread/resume","params":{"threadId":"thread-1"}}` + "\n")
	if err := p.forwardClientInput(request); err != nil {
		t.Fatal(err)
	}
	response := strings.NewReader(`{"id":9,"result":{"thread":{"id":"thread-1","cwd":"/workspace/two"}}}` + "\n")
	if err := p.forwardServerOutput(response, io.Discard); err != nil {
		t.Fatal(err)
	}
	if directory != "/workspace/two" {
		t.Fatalf("unexpected resumed project directory: %q", directory)
	}
}

func TestBrokerRegistryKeepsConcurrentConversationsSeparate(t *testing.T) {
	registry := newBrokerRegistry()
	registrations := []sessionRegistration{
		{SessionID: "session-one", ProjectID: "codex_bridge", ProjectName: "Codex Bridge", ProjectDirectory: "/workspace/codex_bridge", CallbackURL: "http://127.0.0.1:10001", CallbackSecret: strings.Repeat("a", 32)},
		{SessionID: "session-two", ProjectID: "apiserve", ProjectName: "apiserve", ProjectDirectory: "/workspace/apiserve", CallbackURL: "http://127.0.0.1:10002", CallbackSecret: strings.Repeat("b", 32)},
		{SessionID: "session-three", ProjectID: "codex_bridge", ProjectName: "Codex Bridge", ProjectDirectory: "/workspace/codex_bridge", CallbackURL: "http://127.0.0.1:10003", CallbackSecret: strings.Repeat("c", 32)},
	}
	for _, registration := range registrations {
		if _, err := registry.register(registration); err != nil {
			t.Fatal(err)
		}
	}
	session, ok := registry.session("session-two")
	if !ok {
		t.Fatal("apiserve session was not registered")
	}
	session.hub.recordServerMessage(rpcEnvelope{
		Method: "item/agentMessage/delta",
		Params: json.RawMessage(`{"threadId":"thread-apiserve","delta":"bonjour"}`),
	})

	snapshot := registry.snapshot(0)
	if len(snapshot.Sessions) != 3 {
		t.Fatalf("expected three independent sessions, got %d", len(snapshot.Sessions))
	}
	var apiserveEvents int
	for _, event := range snapshot.Events {
		if event.SessionID == "session-two" && event.Kind == "message_delta" {
			apiserveEvents++
		}
	}
	if apiserveEvents != 1 {
		t.Fatalf("expected one event routed only to apiserve, got %d", apiserveEvents)
	}
}

func TestBrokerRegistrationRefreshIsIdempotent(t *testing.T) {
	registry := newBrokerRegistry()
	registration := sessionRegistration{
		SessionID:        "session-one",
		ProjectID:        "overview",
		ProjectName:      "Codex Bridge",
		ProjectDirectory: "/workspace/codex_bridge",
		CallbackURL:      "http://127.0.0.1:10001",
		CallbackSecret:   strings.Repeat("a", 32),
	}
	if _, err := registry.register(registration); err != nil {
		t.Fatal(err)
	}
	first := registry.snapshot(0)
	if _, err := registry.register(registration); err != nil {
		t.Fatal(err)
	}
	second := registry.snapshot(0)

	if len(second.Sessions) != 1 {
		t.Fatalf("expected one session after refresh, got %d", len(second.Sessions))
	}
	if second.LastSequence != first.LastSequence {
		t.Fatalf("registration refresh emitted a duplicate event: %d -> %d", first.LastSequence, second.LastSequence)
	}
}

func TestBrokerRegistrationRestoresLiveConversationState(t *testing.T) {
	registry := newBrokerRegistry()
	registration := sessionRegistration{
		SessionID:        "session-live",
		ProjectID:        "codex-bridge",
		ProjectName:      "Codex Bridge",
		ProjectDirectory: "/workspace/codex_bridge",
		CallbackURL:      "http://127.0.0.1:10001",
		CallbackSecret:   strings.Repeat("a", 32),
		HasState:         true,
		Connected:        true,
		ThreadID:         "thread-live",
		TurnID:           "turn-live",
		TurnInProgress:   true,
		Approvals: []registeredApproval{{
			Value: approval{
				ID:        "approval-live",
				Method:    "item/commandExecution/requestApproval",
				CreatedAt: time.Now().UTC(),
			},
			RPCID: json.RawMessage("42"),
		}},
	}
	if _, err := registry.register(registration); err != nil {
		t.Fatal(err)
	}

	snapshot := registry.snapshot(0)
	if len(snapshot.Sessions) != 1 {
		t.Fatalf("expected one session, got %d", len(snapshot.Sessions))
	}
	session := snapshot.Sessions[0]
	if !session.Connected || !session.TurnInProgress || session.ThreadID != "thread-live" || session.TurnID != "turn-live" {
		t.Fatalf("conversation state was not restored: %#v", session)
	}
	if session.PendingApprovals != 1 || len(session.Approvals) != 1 {
		t.Fatalf("pending approvals were not restored: %#v", session.Approvals)
	}
	registeredSession, _ := registry.session("session-live")
	pending, ok := registeredSession.hub.getApproval("approval-live")
	if !ok || string(pending.RPCID) != "42" {
		t.Fatalf("approval RPC state was not restored: %#v", pending)
	}
}

func TestBrokerSnapshotMarksExpiredRegistrationOffline(t *testing.T) {
	registry := newBrokerRegistry()
	registration := sessionRegistration{
		SessionID:        "session-stale",
		ProjectID:        "codex-bridge",
		ProjectName:      "Codex Bridge",
		ProjectDirectory: "/workspace/codex_bridge",
		CallbackURL:      "http://127.0.0.1:10001",
		CallbackSecret:   strings.Repeat("a", 32),
	}
	session, err := registry.register(registration)
	if err != nil {
		t.Fatal(err)
	}
	registry.mu.Lock()
	session.lastSeen = time.Now().Add(-registrationStaleAfter - time.Second)
	registry.mu.Unlock()

	snapshot := registry.snapshot(0)
	if len(snapshot.Sessions) != 1 || snapshot.Sessions[0].Connected {
		t.Fatalf("stale registration should be reported offline: %#v", snapshot.Sessions)
	}
}

func TestBrokerRegistryClosesConversationAndRejectsReregistration(t *testing.T) {
	registry := newBrokerRegistry()
	registration := sessionRegistration{
		SessionID:        "session-one",
		ProjectID:        "overview",
		ProjectName:      "Codex Bridge",
		ProjectDirectory: "/workspace/codex_bridge",
		CallbackURL:      "http://127.0.0.1:10001",
		CallbackSecret:   strings.Repeat("a", 32),
	}
	if _, err := registry.register(registration); err != nil {
		t.Fatal(err)
	}
	if _, ok := registry.closeSession(registration.SessionID); !ok {
		t.Fatal("expected the registered conversation to close")
	}

	snapshot := registry.snapshot(0)
	if len(snapshot.Sessions) != 0 {
		t.Fatalf("expected no session after closing, got %d", len(snapshot.Sessions))
	}
	if len(snapshot.Events) == 0 || snapshot.Events[len(snapshot.Events)-1].Kind != "conversation_closed" {
		t.Fatal("expected a conversation_closed event")
	}
	if _, err := registry.register(registration); err == nil {
		t.Fatal("expected a closed conversation not to register again")
	}
}

func TestBrokerRegistryPersistsConversationName(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conversation-names.json")
	registration := sessionRegistration{
		SessionID:        "session-renamed",
		ProjectID:        "bridge",
		ProjectName:      "Codex Bridge",
		ProjectDirectory: "/workspace/codex_bridge",
		CallbackURL:      "http://127.0.0.1:10001",
		CallbackSecret:   strings.Repeat("a", 32),
	}
	registry := newBrokerRegistryWithNames(newConversationNameStore(path))
	if _, err := registry.register(registration); err != nil {
		t.Fatal(err)
	}
	if err := registry.renameSession(registration.SessionID, "Incident client"); err != nil {
		t.Fatal(err)
	}
	if got := registry.snapshot(0).Sessions[0].DisplayName; got != "Incident client" {
		t.Fatalf("unexpected display name: %q", got)
	}
	events := registry.snapshot(0).Events
	if len(events) == 0 || events[len(events)-1].Kind != "conversation_renamed" {
		t.Fatal("expected the rename to be broadcast to connected applications")
	}

	restarted := newBrokerRegistryWithNames(newConversationNameStore(path))
	if _, err := restarted.register(registration); err != nil {
		t.Fatal(err)
	}
	if got := restarted.snapshot(0).Sessions[0].DisplayName; got != "Incident client" {
		t.Fatalf("display name was not restored: %q", got)
	}
	if _, ok := restarted.closeSession(registration.SessionID); !ok {
		t.Fatal("expected renamed conversation to close")
	}
	if got := newConversationNameStore(path).Get(registration.SessionID); got != "" {
		t.Fatalf("closed conversation name should be deleted, got %q", got)
	}
}

func TestBackgroundOutputCannotReopenOrReplaceATurn(t *testing.T) {
	h := newHub(config{})
	record := func(method, id string) {
		h.recordServerMessage(rpcEnvelope{Method: method, Params: mustJSON(map[string]any{
			"threadId": "thread", "turnId": id, "turn": map[string]any{"id": id, "startedAt": 100},
		})})
	}
	record("turn/started", "latest")
	record("turn/completed", "latest")
	record("item/commandExecution/outputDelta", "older")
	record("item/completed", "latest")
	s := h.snapshot(0)
	if s.TurnInProgress || s.TurnStartedAt != nil || s.TurnID != "latest" || len(s.Events) != 4 {
		t.Fatalf("late output changed completed state or was discarded: %+v", s)
	}
	record("turn/started", "next")
	record("item/commandExecution/outputDelta", "older")
	record("turn/completed", "latest")
	s = h.snapshot(0)
	if !s.TurnInProgress || s.TurnID != "next" || s.TurnStartedAt == nil {
		t.Fatal("late events replaced the active turn")
	}
}
