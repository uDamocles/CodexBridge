package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestEilikSelectsSuccessfulCompletionsAndPendingResponseRequests(t *testing.T) {
	for _, test := range []struct {
		event  bridgeEvent
		action string
	}{
		{bridgeEvent{Kind: "turn_completed", SessionID: "one", Data: json.RawMessage(`{"turn":{"id":"t","status":"completed"}}`)}, "done"},
		{bridgeEvent{Kind: "turn_completed", Data: json.RawMessage(`{"turn":{"status":"interrupted"}}`)}, ""},
		{bridgeEvent{Kind: "turn_completed", Data: json.RawMessage(`{"turn":{"status":"failed"}}`)}, ""},
		{bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"id":"a","method":"item/permissions/requestApproval"}`)}, "question"},
		{bridgeEvent{Kind: "approval", Data: json.RawMessage(`{"id":"b","method":"item/tool/requestUserInput"}`)}, ""},
		{bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"id":"q","method":"item/tool/requestUserInput","questions":[{"id":"a","question":"Quel profil utiliser ?"}]}`)}, "question"},
		{bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"id":"q","method":"tool/requestUserInput","questions":[{"id":"a","question":"Confirmer ce choix ?"}]}`)}, "question"},
		{bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"id":"q","method":"item/tool/requestUserInput","questions":[]}`)}, ""},
		{bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"id":"q","method":"item/tool/requestUserInput","questions":[{"question":" "}]}`)}, ""},
		{bridgeEvent{Kind: "message", Text: "Quel profil utiliser ?"}, ""},
		{bridgeEvent{Method: "item/started", SessionID: "one", Data: json.RawMessage(`{"item":{"id":"u","type":"userMessage","content":[{"type":"text","text":"Continue"}]}}`)}, "military_salute"},
		{bridgeEvent{Method: "item/completed", SessionID: "one", Data: json.RawMessage(`{"item":{"id":"u","type":"userMessage","content":"Continue"}}`)}, "military_salute"},
		{bridgeEvent{Method: "item/completed", SessionID: "one", Data: json.RawMessage(`{"item":{"id":"u","type":"userMessage","content":" "}}`)}, ""},
		{bridgeEvent{Method: "item/completed", SessionID: "one", Data: json.RawMessage(`{"item":{"id":"u","type":"userMessage","content":[]}}`)}, ""},
		{bridgeEvent{Method: "item/started", SessionID: "one", Data: json.RawMessage(`{"item":{"id":"a","type":"agentMessage","text":"Je continue"}}`)}, ""},
		{bridgeEvent{Method: "turn/started", Kind: "turn_started", SessionID: "one", Data: json.RawMessage(`{"turn":{"id":"t","items":[]}}`)}, ""},
		{bridgeEvent{Kind: "approval", Data: json.RawMessage(`{"id":"c","method":"item/commandExecution/requestApproval","command":"codex-mobile-bridge notify-eilik permission"}`)}, ""},
		{bridgeEvent{Method: "console/permissionRequested", Sequence: 3}, ""},
		{bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"method":"item/permissions/requestApproval"}`)}, ""},
	} {
		got, ok := eilikNoticeForEvent(test.event)
		if got.Action != test.action || ok != (test.action != "") {
			t.Fatalf("event %s selected %#v", test.event.Kind, got)
		}
	}
}
func TestEilikRespectsPowerNightAndOptionalBridgeSilence(t *testing.T) {
	for _, test := range []struct {
		label                             string
		known, on, night, silent, respect bool
		want                              int
	}{
		{"on, bridge silence explicitly exempt", true, true, false, true, false, 1},
		{"off", true, false, false, false, false, 0},
		{"unknown", false, true, false, false, false, 0},
		{"night", true, true, true, false, false, 0},
		{"bridge silence respected", true, true, false, true, true, 0},
	} {
		t.Run(test.label, func(t *testing.T) {
			posts := 0
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch r.URL.Path {
				case "/api/v1/health":
					fmt.Fprintf(w, `{"ok":true,"power":{"known":%t,"on":%t},"night":{"enabled":%t}}`, test.known, test.on, test.night)
				case "/api/v1/jobs":
					posts++
					w.WriteHeader(202)
					fmt.Fprint(w, `{"id":"job"}`)
				case "/api/v1/jobs/job":
					fmt.Fprint(w, `{"status":"completed"}`)
				default:
					t.Errorf("unexpected request: %s", r.URL.Path)
				}
			}))
			defer server.Close()
			settings := filepath.Join(t.TempDir(), "settings.json")
			os.WriteFile(settings, []byte(fmt.Sprintf(`{"silentMode":%t}`, test.silent)), 0600)
			n := &eilikNotifier{config: eilikConfig{URL: server.URL, RespectSilentMode: test.respect}, settingsPath: settings, client: server.Client()}
			if err := n.deliver(context.Background(), "military_salute"); err != nil {
				t.Fatal(err)
			}
			if posts != test.want {
				t.Fatalf("posted %d jobs, want %d", posts, test.want)
			}
		})
	}
}
func TestEilikSerializesInstancesAndDeduplicatesOneTurn(t *testing.T) {
	var mu sync.Mutex
	var actions []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/health":
			fmt.Fprint(w, `{"ok":true,"power":{"known":true,"on":true},"night":{"enabled":false}}`)
		case "/api/v1/jobs":
			var body struct{ Steps []struct{ Name string } }
			json.NewDecoder(r.Body).Decode(&body)
			mu.Lock()
			actions = append(actions, body.Steps[0].Name)
			mu.Unlock()
			w.WriteHeader(202)
			fmt.Fprint(w, `{"id":"job"}`)
		case "/api/v1/jobs/job":
			fmt.Fprint(w, `{"status":"completed"}`)
		}
	}))
	defer server.Close()
	directory := t.TempDir()
	path := filepath.Join(directory, "eilik.json")
	cfg, _ := json.Marshal(eilikConfig{Enabled: true, URL: server.URL})
	os.WriteFile(path, cfg, 0600)
	n, err := newEilikNotifier(path, filepath.Join(directory, "settings.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer n.Close()
	n.approvalPending = func(session, id string) bool { return session == "one" && id == "a" }
	event := bridgeEvent{Kind: "turn_completed", SessionID: "one", TurnID: "t1", Data: json.RawMessage(`{"turn":{"status":"completed"}}`)}
	n.Enqueue(event)
	n.Enqueue(event)
	event.SessionID = "two"
	n.Enqueue(event)
	n.Enqueue(bridgeEvent{Method: "item/started", SessionID: "one", Data: json.RawMessage(`{"item":{"id":"new-instruction","type":"userMessage","content":"Continue"}}`)})
	n.Enqueue(bridgeEvent{Kind: "approval", SessionID: "one", Data: json.RawMessage(`{"id":"a","method":"item/fileChange/requestApproval"}`)})
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		mu.Lock()
		length := len(actions)
		mu.Unlock()
		if length == 4 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	mu.Lock()
	defer mu.Unlock()
	if strings.Join(actions, ",") != "done,done,military_salute,question" {
		t.Fatalf("unexpected actions: %v", actions)
	}
}
func TestEilikRefusesCredentialDeliveryOutsideLoopback(t *testing.T) {
	for _, address := range []string{"http://example.com:8765", "https://127.0.0.1:8765", "http://user@127.0.0.1:8765", "http://127.0.0.1:8765/path"} {
		path := filepath.Join(t.TempDir(), "config.json")
		raw, _ := json.Marshal(eilikConfig{Enabled: true, URL: address})
		os.WriteFile(path, raw, 0600)
		if n, err := newEilikNotifier(path, "none"); err == nil {
			n.Close()
			t.Fatalf("accepted %s", address)
		}
	}
}

func TestConsolePermissionIsSilentBeforeAutomaticReview(t *testing.T) {
	broker := &brokerServer{registry: newBrokerRegistry()}
	var published bridgeEvent
	broker.registry.onPublish = func(_ string, event bridgeEvent) {
		if event.Method == "console/permissionRequested" {
			published = event
		}
	}
	body, _ := json.Marshal(consoleHookEvent{SessionID: "console", CWD: t.TempDir(), HookEventName: "PermissionRequest", TurnID: "t", ToolName: "Bash", ToolInput: json.RawMessage(`{"command":"go test"}`)})
	recorder := httptest.NewRecorder()
	broker.handleConsoleHook(recorder, httptest.NewRequest("POST", "/internal/v1/hooks", nil), body)
	if recorder.Code != 200 || published.Method != "" {
		t.Fatalf("pre-review hook must stay silent: %d %#v", recorder.Code, published)
	}
	if pending := broker.registry.snapshot(0).Sessions[0].Approvals; len(pending) != 0 {
		t.Fatal("notification created an actionable approval")
	}
	var output strings.Builder
	writeConsoleHookNoop("PermissionRequest", &output)
	if output.Len() != 0 {
		t.Fatalf("permission hook must not emit a decision: %s", output.String())
	}
}
func TestEilikInstructionsPreserveExistingGlobalPreferences(t *testing.T) {
	path := filepath.Join(t.TempDir(), "AGENTS.md")
	os.WriteFile(path, []byte("Keep my existing preferences.\n"), 0600)
	for range 2 {
		if err := upsertEilikInstructions(path, "/opt/bridge"); err != nil {
			t.Fatal(err)
		}
	}
	contents, _ := os.ReadFile(path)
	if !strings.HasPrefix(string(contents), "Keep my existing preferences.") || strings.Count(string(contents), "## Global Eilik notifications") != 1 {
		t.Fatal(string(contents))
	}
	if strings.Contains(string(contents), "immediately before an operation") || !strings.Contains(string(contents), "only for an unresolved authorization") {
		t.Fatal("instructions must never anticipate automatic review")
	}
	if !strings.Contains(string(contents), "military_salute") || !strings.Contains(string(contents), "UserPromptSubmit") {
		t.Fatal("global prompt notification instructions missing")
	}
}

func TestEilikSalutesEachMessageOnceAcrossItemAndTurnEvents(t *testing.T) {
	n := &eilikNotifier{queue: make(chan eilikNotice, 16), seen: make(map[string]time.Time)}
	item := json.RawMessage(`{"id":"u1","type":"userMessage","content":[{"type":"text","text":"Continue"}]}`)
	n.Enqueue(bridgeEvent{Method: "turn/started", SessionID: "s", TurnID: "t", Data: mustJSON(map[string]any{"turn": map[string]any{"items": []json.RawMessage{item}}})})
	e := bridgeEvent{Method: "item/started", SessionID: "s", TurnID: "t", Data: mustJSON(map[string]any{"item": item})}
	n.Enqueue(e)
	e.Method = "item/completed"
	n.Enqueue(e)
	e.Data = json.RawMessage(`{"item":{"id":"u2","type":"userMessage","content":"Another instruction in the same turn"}}`)
	n.Enqueue(e)
	e.SessionID = "other"
	n.Enqueue(e)
	if len(n.queue) != 3 {
		t.Fatalf("got %d notices, want one per message and session", len(n.queue))
	}
	for len(n.queue) > 0 {
		if notice := <-n.queue; notice.Action != "military_salute" {
			t.Fatal(notice)
		}
	}
}

func TestConsoleFollowUpsInSameTurnHaveDistinctSalutes(t *testing.T) {
	n := &eilikNotifier{queue: make(chan eilikNotice, 8), seen: make(map[string]time.Time)}
	registry := newBrokerRegistry()
	registry.onPublish = func(_ string, e bridgeEvent) { n.Enqueue(e) }
	session, err := registry.register(sessionRegistration{SessionID: "native", Source: "console", ProjectDirectory: t.TempDir()})
	if err != nil {
		t.Fatal(err)
	}
	for range 2 {
		recordConsoleHookEvent(session, consoleHookEvent{SessionID: "native", TurnID: "same", HookEventName: "UserPromptSubmit", Prompt: "Continue"})
	}
	if len(n.queue) != 2 {
		t.Fatalf("got %d salutes for two submitted instructions", len(n.queue))
	}
	a, b := <-n.queue, <-n.queue
	if a.Action != "military_salute" || b.Action != "military_salute" || a.Key == b.Key {
		t.Fatal("native follow-ups must have distinct message IDs")
	}
}

func TestEilikRequiresLiveResponseAndCancelsResolvedRequests(t *testing.T) {
	for _, method := range []string{"item/commandExecution/requestApproval", "item/tool/requestUserInput", "tool/requestUserInput"} {
		t.Run(method, func(t *testing.T) {
			registry := newBrokerRegistry()
			session, err := registry.register(sessionRegistration{SessionID: "s", ProjectID: "p", ProjectDirectory: t.TempDir(), CallbackURL: "http://127.0.0.1:9999", CallbackSecret: strings.Repeat("x", 32)})
			if err != nil {
				t.Fatal(err)
			}
			session.hub.restoreConversationState("s", "t", true)
			posts := 0
			busy := false
			resolveOnHealth := false
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch r.URL.Path {
				case "/api/v1/health":
					if resolveOnHealth {
						session.hub.takeApproval("a")
					}
					fmt.Fprintf(w, `{"ok":true,"busy":%t,"power":{"known":true,"on":true}}`, busy)
				case "/api/v1/jobs":
					posts++
					w.WriteHeader(202)
					fmt.Fprint(w, `{"id":"job"}`)
				case "/api/v1/jobs/job":
					fmt.Fprint(w, `{"status":"completed"}`)
				}
			}))
			defer server.Close()
			n := &eilikNotifier{config: eilikConfig{URL: server.URL}, client: server.Client(), queue: make(chan eilikNotice, 8), seen: make(map[string]time.Time)}
			n.setApprovalRegistry(registry)
			broker := &brokerServer{registry: registry, eilik: n}
			requestPermission := func() bool {
				recorder := httptest.NewRecorder()
				broker.handleEilikNotice(recorder, httptest.NewRequest("POST", "/internal/v1/eilik", nil), []byte(`{"session_id":"s","event":"permission"}`))
				if recorder.Code != 200 {
					t.Fatal(recorder.Code)
				}
				return strings.Contains(recorder.Body.String(), `"queued":true`)
			}
			if requestPermission() || len(n.queue) != 0 {
				t.Fatal("a speculative fallback must not queue a question")
			}
			pending := approval{ID: "a", TurnID: "t", Method: method, Questions: json.RawMessage(`[{"id":"q","question":"Quel profil utiliser ?"}]`), RPCID: json.RawMessage(`42`)}
			session.hub.restoreApproval(pending)
			if !requestPermission() {
				t.Fatal("an actual outstanding approval must be selected")
			}
			notice := <-n.queue
			session.hub.recordClientResponse(rpcEnvelope{ID: json.RawMessage(`42`), Result: json.RawMessage(`{"decision":"accept"}`)})
			if err := n.deliverNotice(context.Background(), notice); err != nil {
				t.Fatal(err)
			}
			if posts != 0 {
				t.Fatal("a request resolved during the grace period must stay silent")
			}
			session.hub.restoreApproval(pending)
			notice.NotBefore = time.Time{}
			resolveOnHealth, busy = true, true
			if err := n.deliverNotice(context.Background(), notice); err != nil {
				t.Fatal(err)
			}
			if posts != 0 {
				t.Fatal("a request resolved while the robot is busy must stay silent")
			}
			session.hub.restoreApproval(pending)
			resolveOnHealth, busy = true, false
			if err := n.deliverNotice(context.Background(), notice); err != nil {
				t.Fatal(err)
			}
			if posts != 0 {
				t.Fatal("must recheck just before playing")
			}
			session.hub.restoreApproval(pending)
			resolveOnHealth = false
			if err := n.deliverNotice(context.Background(), notice); err != nil {
				t.Fatal(err)
			}
			if posts != 1 {
				t.Fatal("must announce a live manual approval exactly once")
			}
			session.hub.restoreConversationState("s", "t", false)
			if n.stillNeeded(notice) {
				t.Fatal("finished or interrupted turns must cancel questions")
			}
			session.hub.restoreConversationState("s", "t", true)
			session.hub.setConnected(false)
			if n.stillNeeded(notice) {
				t.Fatal("disconnected sessions must cancel questions")
			}
		})
	}
}
