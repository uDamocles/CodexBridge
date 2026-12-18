package main

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/net/websocket"
)

type fakeConsoleServer struct {
	model        string
	effort       string
	mu           sync.Mutex
	ws           *websocket.Conn
	requests     chan rpcEnvelope
	loaded       bool
	source       string
	canInput     bool
	active       bool
	dir          string
	largeHistory bool
	savedHistory bool
}

func (f *fakeConsoleServer) send(value any) {
	f.mu.Lock()
	defer f.mu.Unlock()
	_ = websocket.JSON.Send(f.ws, value)
}

func startFakeConsole(t *testing.T) (*consoleConnection, *fakeConsoleServer) {
	t.Helper()
	f := &fakeConsoleServer{requests: make(chan rpcEnvelope, 100), loaded: true, source: "cli", canInput: true, active: true, dir: t.TempDir()}
	// macOS Unix socket paths must be shorter than 104 bytes.
	socketDirectory, err := os.MkdirTemp("/tmp", "bridge-peer-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(socketDirectory) })
	path := filepath.Join(socketDirectory, "s")
	listener, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	server := &http.Server{Handler: websocket.Handler(func(ws *websocket.Conn) {
		f.mu.Lock()
		f.ws = ws
		f.mu.Unlock()
		for {
			var message rpcEnvelope
			if websocket.JSON.Receive(ws, &message) != nil {
				return
			}
			f.requests <- message
			if message.Method == "" || message.Method == "initialized" {
				continue
			}
			var result any = map[string]any{}
			f.mu.Lock()
			switch message.Method {
			case "thread/list":
				params := decodeObject(message.Params)
				if params["cursor"] == nil {
					result = map[string]any{"nextCursor": "page2", "data": []any{
						map[string]any{"id": "stored", "cwd": f.dir, "updatedAt": 10, "name": "Saved"},
						map[string]any{"id": "other", "cwd": f.dir + "-elsewhere"},
						map[string]any{"id": "temporary", "cwd": f.dir, "ephemeral": true},
					}}
				} else {
					result = map[string]any{"data": []any{map[string]any{"id": "stored", "cwd": f.dir}, map[string]any{"id": "recent", "cwd": f.dir, "updatedAt": 20}}}
				}
			case "thread/turns/list":
				result = map[string]any{"data": []any{map[string]any{"id": "active-turn", "itemsView": "summary", "status": "completed"}}, "nextCursor": "past"}
			case "thread/items/list":
				params := decodeObject(message.Params)
				entry := func(id, kind string, stamp int64) map[string]any {
					return map[string]any{"turnId": "active-turn", "startedAtMs": stamp, "completedAtMs": stamp + 1, "item": map[string]any{"id": id, "type": kind, "text": id}}
				}
				if params["cursor"] == nil {
					result = map[string]any{"nextCursor": "older", "data": []any{entry("newest", "agentMessage", 3003), entry("steered", "userMessage", 2002)}}
				} else {
					result = map[string]any{"data": []any{entry("previous-user", "userMessage", 1001)}}
				}
			case "thread/start":
				result = map[string]any{"thread": map[string]any{"id": "created-thread", "cwd": f.dir, "source": "cli", "status": map[string]any{"type": "idle"}}}
			case "thread/loaded/list":
				ids := []string{}
				if f.loaded {
					ids = append(ids, "console-thread")
				}
				result = map[string]any{"data": ids}
			case "thread/read", "thread/resume":
				threadID := stringValue(decodeObject(message.Params), "threadId")
				status := "idle"
				if threadID == "stored" {
					status = "notLoaded"
				}
				if f.active {
					status = "active"
				}
				result = map[string]any{
					"thread": map[string]any{"id": threadID, "cwd": f.dir, "name": "Ma console", "source": f.source,
						"model": f.model, "reasoningEffort": f.effort,
						"canAcceptDirectInput": f.canInput, "status": map[string]any{"type": status}},
					"initialTurnsPage": map[string]any{"data": []any{map[string]any{
						"id": "active-turn", "status": "inProgress", "items": []any{map[string]any{
							"id": "previous-user", "type": "userMessage", "content": []any{map[string]any{"type": "text", "text": "Message antérieur"}},
						}},
					}}},
				}
				if f.savedHistory {
					result.(map[string]any)["initialTurnsPage"].(map[string]any)["data"].([]any)[0].(map[string]any)["itemsView"] = "summary"
				}
				params := decodeObject(message.Params)
				page, _ := params["initialTurnsPage"].(map[string]any)
				if f.largeHistory && message.Method == "thread/resume" && page["itemsView"] == "full" {
					// Simulate a valid full-history response that exceeds the
					// client's 16 MiB frame limit, as real long threads can do.
					result.(map[string]any)["initialTurnsPage"] = map[string]any{
						"data": []any{map[string]any{"id": "large-turn", "status": "completed", "items": []any{
							map[string]any{"id": "large-output", "type": "commandExecution", "aggregatedOutput": strings.Repeat("x", 17*1024*1024)},
						}}},
					}
				}
			case "turn/start":
				result = map[string]any{"turn": map[string]any{"id": "new-turn"}}
			}
			f.mu.Unlock()
			f.send(map[string]any{"id": message.ID, "result": result})
		}
	})}
	go func() { _ = server.Serve(listener) }()
	t.Cleanup(func() { _ = server.Close() })
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	c, err := connectConsole(ctx, newBrokerRegistry(), path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = c.ws.Close(); <-c.done })
	return c, f
}

func waitConsole(t *testing.T, condition func() bool) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if condition() {
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatal("console state did not converge")
}

func nextConsoleRequest(t *testing.T, f *fakeConsoleServer, method string) rpcEnvelope {
	t.Helper()
	for {
		select {
		case request := <-f.requests:
			if request.Method == method {
				return request
			}
		case <-time.After(2 * time.Second):
			t.Fatalf("missing request %q", method)
		}
	}
}

func TestConsolePeerControlsExistingConversation(t *testing.T) {
	c, f := startFakeConsole(t)
	ctx := context.Background()
	if err := c.reconcile(ctx); err != nil {
		t.Fatal(err)
	}
	snapshot := c.registry.snapshot(0)
	if len(snapshot.Sessions) != 1 {
		t.Fatalf("expected joined console, got %#v", snapshot.Sessions)
	}
	summary := snapshot.Sessions[0]
	if !summary.CanPrompt || !summary.CanInterrupt || !summary.CanApprove || !summary.Connected || !summary.TurnInProgress || summary.TurnID != "active-turn" {
		t.Fatalf("incomplete console capabilities: %#v", summary)
	}
	resume := nextConsoleRequest(t, f, "thread/resume")
	params := decodeObject(resume.Params)
	if len(params) != 3 || params["threadId"] != "console-thread" || params["excludeTurns"] != true {
		t.Fatalf("joining must preserve all thread configuration: %s", resume.Params)
	}
	for _, event := range snapshot.Events {
		if event.Method == "item/completed" && !event.Replayed {
			t.Fatal("history must not trigger notifications")
		}
	}
	session, _ := c.registry.session("console-thread")
	// Exercise the same dispatch used by authenticated mobile endpoints.
	b := &brokerServer{registry: c.registry}
	_, err := b.callSession(session.id, proxyCommand{Action: "prompt", Text: "Continue", ImagePath: "/tmp/capture.png", ThreadID: session.id})
	if err != nil {
		t.Fatal(err)
	}
	steer := decodeObject(nextConsoleRequest(t, f, "turn/steer").Params)
	if steer["expectedTurnId"] != "active-turn" || len(steer["input"].([]any)) != 2 {
		t.Fatalf("expected steering with image: %#v", steer)
	}
	if _, err := b.callSession(session.id, proxyCommand{Action: "interrupt"}); err != nil {
		t.Fatal(err)
	}
	interrupt := decodeObject(nextConsoleRequest(t, f, "turn/interrupt").Params)
	if interrupt["threadId"] != session.id || interrupt["turnId"] != "active-turn" {
		t.Fatalf("wrong interrupt target: %#v", interrupt)
	}
	f.send(rpcEnvelope{Method: "turn/completed", Params: mustJSON(map[string]any{"threadId": session.id, "turn": map[string]any{"id": "active-turn", "status": "interrupted"}})})
	waitConsole(t, func() bool { return !session.hub.snapshot(0).TurnInProgress })
	if _, err := b.callSession(session.id, proxyCommand{Action: "prompt", Text: "Nouvelle instruction"}); err != nil {
		t.Fatal(err)
	}
	nextConsoleRequest(t, f, "turn/start")
	if _, err := b.callSession(session.id, proxyCommand{Action: "prompt", Text: "test", ThreadID: "another-thread"}); err == nil {
		t.Fatal("cross-thread input must be rejected")
	}
}

func TestConsoleLargeHistoryDoesNotDisconnectSharedPeer(t *testing.T) {
	c, f := startFakeConsole(t)
	f.mu.Lock()
	f.largeHistory = true
	f.mu.Unlock()
	for poll := 0; poll < 3; poll++ {
		if err := c.reconcile(context.Background()); err != nil {
			t.Fatal(err)
		}
		snapshot := c.registry.snapshot(0)
		if len(snapshot.Sessions) != 1 || !snapshot.Sessions[0].Connected || !snapshot.Sessions[0].CanPrompt {
			t.Fatal("history loading disconnected the conversation or revoked control")
		}
		select {
		case <-c.done:
			t.Fatal("large history closed the shared connection")
		default:
		}
	}
	read := nextConsoleRequest(t, f, "thread/read")
	if decodeObject(read.Params)["includeTurns"] != false {
		t.Fatal("discovery must request only thread metadata")
	}
	resume := nextConsoleRequest(t, f, "thread/resume")
	params := decodeObject(resume.Params)
	page, _ := params["initialTurnsPage"].(map[string]any)
	if params["excludeTurns"] != true || page["itemsView"] != "summary" || page["limit"] != float64(5) {
		t.Fatal("resume must bootstrap a compact recent history")
	}
	// The history is compact, but live events still carry their complete text.
	session, _ := c.registry.session("console-thread")
	f.send(rpcEnvelope{Method: "item/agentMessage/delta", Params: mustJSON(map[string]any{
		"threadId": session.id, "turnId": "live-turn", "itemId": "live-message", "delta": "New live reply",
	})})
	waitConsole(t, func() bool {
		for _, event := range session.hub.snapshot(0).Events {
			if event.Kind == "message_delta" && event.Text == "New live reply" {
				return true
			}
		}
		return false
	})
}

func TestConsoleApprovalsResolveFromEitherClient(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	session, _ := c.registry.session("console-thread")
	f.send(rpcEnvelope{ID: json.RawMessage(`42`), Method: "item/tool/requestUserInput", Params: mustJSON(map[string]any{
		"threadId": session.id, "turnId": "active-turn", "itemId": "question", "questions": []any{map[string]any{"id": "q", "question": "Continuer ?"}},
	})})
	waitConsole(t, func() bool { return len(session.hub.snapshot(0).Approvals) == 1 })
	if _, err := c.execute(context.Background(), session, proxyCommand{Action: "approval", RPCID: json.RawMessage(`42`), Result: json.RawMessage(`{"answers":{"q":{"answers":["Oui"]}}}`)}); err != nil {
		t.Fatal(err)
	}
	answer := nextConsoleRequest(t, f, "")
	if string(answer.ID) != "42" || !strings.Contains(string(answer.Result), "Oui") {
		t.Fatalf("wrong approval response: %#v", answer)
	}
	waitConsole(t, func() bool { return len(session.hub.snapshot(0).Approvals) == 0 })
	f.send(rpcEnvelope{ID: json.RawMessage(`43`), Method: "item/commandExecution/requestApproval", Params: mustJSON(map[string]any{
		"threadId": session.id, "turnId": "active-turn", "command": "go test",
	})})
	waitConsole(t, func() bool { return len(session.hub.snapshot(0).Approvals) == 1 })
	f.send(rpcEnvelope{Method: "serverRequest/resolved", Params: mustJSON(map[string]any{"threadId": session.id, "requestId": 43})})
	waitConsole(t, func() bool { return len(session.hub.snapshot(0).Approvals) == 0 })
}

func TestConsoleHookDoesNotDowngradePeerOrDuplicateEvents(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	before := c.registry.snapshot(0)
	b := &brokerServer{registry: c.registry}
	response := httptest.NewRecorder()
	b.handleConsoleHook(response, nil, mustJSON(consoleHookEvent{SessionID: "console-thread", CWD: f.dir, HookEventName: "Stop"}))
	after := c.registry.snapshot(0)
	if response.Code != http.StatusOK || !after.Sessions[0].CanPrompt || !after.Sessions[0].TurnInProgress || len(after.Events) != len(before.Events) {
		t.Fatalf("hook downgraded the live peer: %#v", after)
	}
}

func TestConsoleCloseOnlyDetachesMobileView(t *testing.T) {
	c, _ := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	b := &brokerServer{registry: c.registry}
	request := httptest.NewRequest(http.MethodDelete, "/", nil)
	request.SetPathValue("session", "console-thread")
	response := httptest.NewRecorder()
	b.handleCloseSession(response, request, nil)
	if response.Code != http.StatusOK {
		t.Fatal(response.Body.String())
	}
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(c.registry.snapshot(0).Sessions) != 0 {
		t.Fatal("closed console must not reappear")
	}
	select {
	case <-c.done:
		t.Fatal("closing a mobile view must not close the shared connection")
	default:
	}
}

func TestConsoleDisconnectRevokesCapabilitiesAndPendingRequests(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	session, _ := c.registry.session("console-thread")
	f.send(rpcEnvelope{ID: json.RawMessage(`42`), Method: "item/tool/requestUserInput", Params: mustJSON(map[string]any{"threadId": session.id})})
	waitConsole(t, func() bool { return len(session.hub.snapshot(0).Approvals) == 1 })
	_ = c.ws.Close()
	<-c.done
	summary := c.registry.snapshot(0).Sessions[0]
	if summary.CanPrompt || summary.CanInterrupt || summary.CanApprove || summary.Connected || summary.PendingApprovals != 0 {
		t.Fatalf("stale console state after disconnect: %#v", summary)
	}
}

func TestConsoleHydrationPreservesNewerLiveTurn(t *testing.T) {
	h := newHub(config{})
	h.recordServerMessage(rpcEnvelope{Method: "turn/completed", Params: json.RawMessage(`{"threadId":"thread","turn":{"id":"newer","status":"completed"}}`)})
	thread := consoleThread{ID: "thread"}
	thread.Status.Type = "active"
	h.hydrateConsole(thread, []consoleTurn{{ID: "older"}}, 0)
	snapshot := h.snapshot(0)
	if snapshot.TurnInProgress || snapshot.TurnID != "newer" {
		t.Fatalf("resume response overwrote newer live state: %#v", snapshot)
	}
}

func TestConsoleDiscoverySkipsNoninteractiveThreads(t *testing.T) {
	for _, source := range []string{"exec", "appServer", "unknown"} {
		t.Run(source, func(t *testing.T) {
			c, f := startFakeConsole(t)
			f.mu.Lock()
			f.source = source
			f.mu.Unlock()
			if err := c.reconcile(context.Background()); err != nil {
				t.Fatal(err)
			}
			if len(c.registry.snapshot(0).Sessions) != 0 {
				t.Fatal("noninteractive thread was joined")
			}
		})
	}
}

func TestConsoleUnloadedThreadLosesControl(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	f.mu.Lock()
	f.loaded = false
	f.mu.Unlock()
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	summary := c.registry.snapshot(0).Sessions[0]
	if summary.Connected || summary.CanPrompt {
		t.Fatal("unloaded thread must not accept input")
	}
}

func TestConsoleLiveDaemonDiscovery(t *testing.T) {
	path := os.Getenv("CODEX_BRIDGE_TEST_CONSOLE_SOCKET")
	if path == "" {
		t.Skip("opt-in read-only smoke test of the running Codex daemon")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	c, err := connectConsole(ctx, newBrokerRegistry(), path)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = c.ws.Close(); <-c.done }()
	if err := c.reconcile(ctx); err != nil {
		t.Fatal(err)
	}
	snapshot := c.registry.snapshot(0)
	if len(snapshot.Sessions) == 0 {
		t.Fatal("no interactive conversation joined")
	}
	for _, session := range snapshot.Sessions {
		if !session.CanPrompt || !session.CanInterrupt || !session.CanApprove || !session.Connected {
			err := c.join(ctx, session.SessionID)
			t.Fatalf("incomplete live capabilities for %s: %v", session.SessionID, err)
		}
	}
	t.Logf("joined %d live conversations without sending any prompt", len(snapshot.Sessions))
}

func TestConsoleModelMetadataFollowsReadOnlyChanges(t *testing.T) {
	c, f := startFakeConsole(t)
	f.mu.Lock()
	f.model, f.effort = "test-model", "high"
	f.mu.Unlock()
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	before := c.registry.snapshot(0)
	if len(before.Sessions) != 1 || before.Sessions[0].Model != "test-model" || before.Sessions[0].ReasoningEffort != "high" {
		t.Fatalf("missing actual model metadata: %#v", before.Sessions)
	}
	// Empty effort is meaningful: /model can remove an explicit effort override.
	f.mu.Lock()
	f.model, f.effort = "another-model", ""
	f.mu.Unlock()
	for len(f.requests) > 0 {
		<-f.requests
	}
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	after := c.registry.snapshot(0)
	if after.Sessions[0].Model != "another-model" || after.Sessions[0].ReasoningEffort != "" {
		t.Fatalf("stale model metadata: %#v", after.Sessions[0])
	}
	if !before.Sessions[0].LastActivity.Equal(after.Sessions[0].LastActivity) {
		t.Fatal("metadata must not make an idle conversation active")
	}
	for len(f.requests) > 0 {
		request := <-f.requests
		if request.Method != "thread/loaded/list" && request.Method != "thread/read" {
			t.Fatalf("metadata refresh must be read only: %s", request.Method)
		}
		if request.Method == "thread/read" && decodeObject(request.Params)["includeTurns"] != false {
			t.Fatal("metadata refresh fetched history")
		}
	}
	session, _ := c.registry.session("console-thread")
	sequence := session.hub.snapshot(0).LastSequence
	session.hub.setModel("another-model", "")
	session.hub.setModel("", "")
	if session.hub.snapshot(0).LastSequence != sequence {
		t.Fatal("unchanged or unknown model emitted redundant updates")
	}
}

func TestTurnStartUsesCodexTimestamp(t *testing.T) {
	h := newHub(config{})
	h.recordServerMessage(rpcEnvelope{Method: "turn/started", Params: mustJSON(map[string]any{"threadId": "t", "turn": map[string]any{"id": "turn", "startedAt": 1700000000}})})
	snapshot := h.snapshot(0)
	if snapshot.TurnStartedAt == nil || snapshot.TurnStartedAt.Unix() != 1700000000 {
		t.Fatal("turn timestamp was not preserved")
	}
}

func TestConsoleMultipleImagesInSinglePromptAfterBackgroundOutput(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	session, _ := c.registry.session("console-thread")
	session.hub.recordServerMessage(rpcEnvelope{Method: "turn/completed", Params: json.RawMessage(`{"threadId":"console-thread","turn":{"id":"active-turn","status":"completed"}}`)})
	session.hub.recordServerMessage(rpcEnvelope{Method: "item/commandExecution/outputDelta", Params: json.RawMessage(`{"threadId":"console-thread","turnId":"older"}`)})
	b := &brokerServer{registry: c.registry, auth: newAuthenticator(strings.Repeat("x", 32))}
	path := "/api/v2/sessions/console-thread/prompts"
	body := []byte(`{"images":[{"data":"iVBORw0KGgo="},{"data":"/9j/AA=="}]}`)
	recorder := httptest.NewRecorder()
	b.externalHandler().ServeHTTP(recorder, makeSignedRequestForPath(strings.Repeat("x", 32), "multi-image", path, body))
	if recorder.Code != http.StatusAccepted {
		t.Fatalf("prompt refused: %s", recorder.Body.String())
	}
	items := decodeObject(nextConsoleRequest(t, f, "turn/start").Params)["input"].([]any)
	if len(items) != 2 {
		t.Fatalf("expected two images, got %v", items)
	}
	for i, ext := range []string{".png", ".jpg"} {
		item := items[i].(map[string]any)
		path := item["path"].(string)
		if item["type"] != "localImage" || !strings.HasSuffix(path, ext) {
			t.Fatalf("bad input: %+v", item)
		}
		if _, err := os.Stat(path); !os.IsNotExist(err) {
			t.Fatal("image not cleaned up")
		}
	}
}

func TestConsoleReplaysPagedMessagesWithOriginalTimes(t *testing.T) {
	c, f := startFakeConsole(t)
	f.mu.Lock()
	f.savedHistory = true
	f.mu.Unlock()
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	var items []bridgeEvent
	for _, e := range c.registry.snapshot(0).Events {
		if e.Kind == "item" {
			items = append(items, e)
		}
	}
	if len(items) != 3 {
		t.Fatalf("expected 3 unique history entries, got %d", len(items))
	}
	for i, id := range []string{"previous-user", "steered", "newest"} {
		if !items[i].Replayed || items[i].ItemID != id || items[i].At.UnixMilli() != int64(1001*(i+1)) {
			t.Fatalf("bad replay %+v", items[i])
		}
	}
	first := decodeObject(nextConsoleRequest(t, f, "thread/items/list").Params)
	second := decodeObject(nextConsoleRequest(t, f, "thread/items/list").Params)
	if first["turnId"] != "active-turn" || first["sortDirection"] != "desc" || second["cursor"] != "older" {
		t.Fatal("incorrect history paging")
	}
}

func TestConsolePlanReview(t *testing.T) {
	c, f := startFakeConsole(t)
	f.mu.Lock()
	f.active, f.model, f.effort = false, "test-model", "high"
	f.mu.Unlock()
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	session, _ := c.registry.session("console-thread")
	h := session.hub
	b := &brokerServer{registry: c.registry}
	call := func(cmd proxyCommand) error { _, err := b.callSession(session.id, cmd); return err }
	record := func(method, data string) {
		h.recordServerMessage(rpcEnvelope{Method: method, Params: json.RawMessage(data)})
	}
	record("thread/settings/updated", `{"threadId":"console-thread","threadSettings":{"model":"test-model","effort":"high","collaborationMode":{"mode":"default","settings":{"developer_instructions":"PRIVATE"}}}}`)
	if strings.Contains(string(mustJSON(h.snapshot(0))), "PRIVATE") {
		t.Fatal("exposed private settings")
	}
	if err := call(proxyCommand{Action: "mode", Mode: "plan"}); err != nil {
		t.Fatal(err)
	}
	checkMode := func(method, expected string) map[string]any {
		params := decodeObject(nextConsoleRequest(t, f, method).Params)
		mode, _ := params["collaborationMode"].(map[string]any)
		settings, _ := mode["settings"].(map[string]any)
		if mode["mode"] != expected || settings["model"] != "test-model" || settings["reasoning_effort"] != "high" || settings["developer_instructions"] != nil {
			t.Fatalf("bad mode: %#v", params)
		}
		return params
	}
	checkMode("thread/settings/update", "plan")
	if err := call(proxyCommand{Action: "prompt", Mode: "plan", Text: "Plan it"}); err != nil {
		t.Fatal(err)
	}
	checkMode("turn/start", "plan")
	record("turn/started", `{"threadId":"console-thread","turn":{"id":"p"}}`)
	if err := call(proxyCommand{Action: "mode", Mode: "default"}); err == nil {
		t.Fatal("changed mode during planning")
	}
	record("item/completed", `{"threadId":"console-thread","turnId":"p","item":{"type":"plan","id":"proposed","text":"## Verified proposal"}}`)
	if h.proposedPlan("proposed") != "" {
		t.Fatal("plan available before completion")
	}
	record("turn/completed", `{"threadId":"console-thread","turn":{"id":"p","status":"completed"}}`)
	snap := h.snapshot(0)
	last := snap.Events[len(snap.Events)-1]
	if snap.PlanID != "proposed" || last.PlanID != "proposed" {
		t.Fatalf("missing plan: %#v", last)
	}
	pushes := pushMessagesForEvent(session, last)
	if len(pushes) != 1 || pushes[0].Data["type"] != "plan_ready" {
		t.Fatalf("wrong notification: %#v", pushes)
	}
	cmd := proxyCommand{Action: "prompt", Mode: "default", PlanID: "proposed", Text: "Implement"}
	if err := call(cmd); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(mustJSON(checkMode("turn/start", "default")["input"])), "## Verified proposal") {
		t.Fatal("missing verified proposal")
	}
	if err := call(cmd); err == nil {
		t.Fatal("plan reused")
	}
	snap = h.snapshot(0)
	if snap.CollaborationMode != "default" || snap.ImplementationTurn != "new-turn" || snap.PlanID != "" {
		t.Fatal("implementation state missing")
	}
	record("turn/started", `{"threadId":"console-thread","turn":{"id":"next"}}`)
	record("item/completed", `{"threadId":"console-thread","turnId":"next","item":{"type":"plan","id":"aborted","text":"draft"}}`)
	record("turn/completed", `{"threadId":"console-thread","turn":{"id":"next","status":"interrupted"}}`)
	if h.snapshot(0).PlanID != "" {
		t.Fatal("interrupted plan ready")
	}
}
