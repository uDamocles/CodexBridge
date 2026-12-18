package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestConsoleHookForwardsToLoopbackBrokerAndReturnsStopNoop(t *testing.T) {
	token := strings.Repeat("h", 32)
	configurationDirectory := t.TempDir()
	tokenPath := filepath.Join(configurationDirectory, "bridge.token")
	if err := os.WriteFile(tokenPath, []byte(token), 0o600); err != nil {
		t.Fatal(err)
	}
	codexHome := filepath.Join(configurationDirectory, "codex")
	if err := os.MkdirAll(codexHome, 0o700); err != nil {
		t.Fatal(err)
	}
	index := "{\"id\":\"thread-console\",\"thread_name\":\"Ancien titre\"}\n" +
		"{\"id\":\"thread-console\",\"thread_name\":\"Titre Codex\"}\n"
	if err := os.WriteFile(filepath.Join(codexHome, "session_index.jsonl"), []byte(index), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_HOME", codexHome)
	received := make(chan consoleHookEvent, 1)
	previousClient := consoleHookHTTPClient
	consoleHookHTTPClient = &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.URL.Path != "/internal/v1/hooks" || request.Header.Get("Authorization") != "Bearer "+token {
			t.Fatalf("unexpected hook request: %s %s", request.Method, request.URL.Path)
		}
		var event consoleHookEvent
		if err := json.NewDecoder(request.Body).Decode(&event); err != nil {
			t.Fatal(err)
		}
		received <- event
		return &http.Response{
			StatusCode: http.StatusOK,
			Header:     make(http.Header),
			Body:       io.NopCloser(strings.NewReader(`{"recorded":true}`)),
		}, nil
	})}
	t.Cleanup(func() { consoleHookHTTPClient = previousClient })

	event := `{"session_id":"thread-console","cwd":"/tmp/project","hook_event_name":"Stop","turn_id":"turn-one","last_assistant_message":"Terminé."}`
	var output bytes.Buffer
	if err := runConsoleHookCommand(
		[]string{"--token-file", tokenPath, "--control-address", "127.0.0.1:8786"},
		strings.NewReader(event),
		&output,
	); err != nil {
		t.Fatal(err)
	}
	if output.String() != "{}\n" {
		t.Fatalf("Stop hook must return valid neutral JSON, got %q", output.String())
	}
	forwarded := <-received
	if forwarded.SessionID != "thread-console" || forwarded.LastAssistantMessage != "Terminé." ||
		forwarded.ConversationTitle != "Titre Codex" {
		t.Fatalf("unexpected forwarded event: %#v", forwarded)
	}
}

func TestConsoleHookSkipsIntelliJProxySessions(t *testing.T) {
	t.Setenv("CODEX_BRIDGE_PROXY_ACTIVE", "1")
	var output bytes.Buffer
	event := `{"session_id":"thread-intellij","cwd":"/tmp/project","hook_event_name":"SessionStart"}`
	if err := runConsoleHookCommand(nil, strings.NewReader(event), &output); err != nil {
		t.Fatal(err)
	}
	if output.Len() != 0 {
		t.Fatalf("unexpected hook output: %q", output.String())
	}
}

func TestBrokerMirrorsConsoleConversationLifecycle(t *testing.T) {
	token := strings.Repeat("b", 32)
	broker := &brokerServer{
		registry: newBrokerRegistry(),
		auth:     newAuthenticator(token),
		client:   &http.Client{},
	}
	projectDirectory := t.TempDir()
	postHook := func(event consoleHookEvent) {
		t.Helper()
		body, err := json.Marshal(event)
		if err != nil {
			t.Fatal(err)
		}
		request := httptest.NewRequest(http.MethodPost, "/internal/v1/hooks", bytes.NewReader(body))
		request.RemoteAddr = "127.0.0.1:32100"
		request.Header.Set("Authorization", "Bearer "+token)
		recorder := httptest.NewRecorder()
		broker.internalHandler().ServeHTTP(recorder, request)
		if recorder.Code != http.StatusOK {
			response, _ := io.ReadAll(recorder.Result().Body)
			t.Fatalf("hook returned %d: %s", recorder.Code, response)
		}
	}

	base := consoleHookEvent{SessionID: "thread-console", CWD: projectDirectory}
	base.HookEventName = "SessionStart"
	postHook(base)
	base.HookEventName = "UserPromptSubmit"
	base.TurnID = "turn-one"
	base.Prompt = "Corrige les tests."
	postHook(base)
	base.HookEventName = "Stop"
	base.LastAssistantMessage = "Les tests sont corrigés."
	base.ConversationTitle = "Correction des tests"
	postHook(base)

	snapshot := broker.registry.snapshot(0)
	if len(snapshot.Sessions) != 1 {
		t.Fatalf("expected one console session, got %#v", snapshot.Sessions)
	}
	session := snapshot.Sessions[0]
	if session.Source != "console" || session.CanPrompt || session.CanInterrupt || session.CanApprove {
		t.Fatalf("unexpected console capabilities: %#v", session)
	}
	if !session.Connected || session.TurnInProgress || session.ThreadID != "thread-console" || session.TurnID != "turn-one" {
		t.Fatalf("unexpected console state: %#v", session)
	}
	if session.DisplayName != "Correction des tests" {
		t.Fatalf("unexpected console conversation title: %q", session.DisplayName)
	}
	var sawUser, sawAssistant, sawCompletion bool
	for _, event := range snapshot.Events {
		if event.SessionID != "thread-console" {
			continue
		}
		switch {
		case event.Method == "item/completed" && strings.Contains(string(event.Data), "Corrige les tests."):
			sawUser = true
		case event.Method == "item/completed" && strings.Contains(string(event.Data), "Les tests sont corrigés."):
			sawAssistant = true
		case event.Kind == "turn_completed":
			sawCompletion = true
		}
	}
	if !sawUser || !sawAssistant || !sawCompletion {
		t.Fatalf("missing mirrored events: user=%t assistant=%t completion=%t events=%#v", sawUser, sawAssistant, sawCompletion, snapshot.Events)
	}
	if err := broker.registry.renameSession(base.SessionID, "Nom choisi"); err != nil {
		t.Fatal(err)
	}
	base.HookEventName = "UserPromptSubmit"
	base.TurnID = "turn-two"
	base.Prompt = "Ce message ne doit pas remplacer le nom choisi."
	base.ConversationTitle = "Nouveau titre Codex"
	postHook(base)
	if got := broker.registry.snapshot(0).Sessions[0].DisplayName; got != "Nom choisi" {
		t.Fatalf("manual conversation title was overwritten: %q", got)
	}

	base.HookEventName = "SessionEnd"
	postHook(base)
	if broker.registry.snapshot(0).Sessions[0].Connected {
		t.Fatal("console session should be disconnected after SessionEnd")
	}
}

func TestConsoleConversationTitleNormalizesAndTruncatesPrompt(t *testing.T) {
	if got := consoleConversationTitle("  Corrige\n  les   tests.  "); got != "Corrige les tests." {
		t.Fatalf("unexpected normalized title: %q", got)
	}
	longPrompt := strings.Repeat("é", 90)
	got := consoleConversationTitle(longPrompt)
	if len([]rune(got)) != 80 || !strings.HasSuffix(got, "…") {
		t.Fatalf("unexpected truncated title: %q (%d runes)", got, len([]rune(got)))
	}
}

func TestConsoleHookInstallationIsIdempotentAndPreservesExistingHooks(t *testing.T) {
	path := filepath.Join(t.TempDir(), "hooks.json")
	existing := `{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"keep-me"}]}]}}`
	if err := os.WriteFile(path, []byte(existing), 0o600); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if err := upsertConsoleHooks(path, "/opt/codex bridge/backend", "/private/token", "127.0.0.1:8786"); err != nil {
			t.Fatal(err)
		}
	}
	contents, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(contents), "keep-me") || strings.Count(string(contents), consoleHookStatus) != 6 {
		t.Fatalf("unexpected installed hooks:\n%s", contents)
	}
}
