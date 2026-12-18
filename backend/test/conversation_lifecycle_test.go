package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/synctest"
	"time"
)

func TestRegistrationAndRestartPreserveInactiveConversationMetadata(t *testing.T) {
	path := filepath.Join(t.TempDir(), "catalog.json")
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(path))
	b := &brokerServer{registry: r}
	at := time.Date(2026, 12, 15, 10, 0, 0, 0, time.UTC)
	response := httptest.NewRecorder()
	b.handleRegistration(response, nil, mustJSON(sessionRegistration{
		SessionID: "inactive", Source: "console", ProjectID: "project", ProjectName: "Project",
		ProjectDirectory: t.TempDir(), DisplayName: "Preserved title", LastActivity: at, HasState: true,
	}))
	if response.Code != http.StatusOK {
		t.Fatal(response.Body.String())
	}
	restored := newBrokerRegistry()
	restored.restoreCatalog(newConversationCatalog(path))
	snapshot := restored.snapshot(0)
	if len(snapshot.Sessions) != 1 || snapshot.Sessions[0].DisplayName != "Preserved title" || !snapshot.Sessions[0].LastActivity.Equal(at) || snapshot.Sessions[0].Connected {
		t.Fatal("inactive routing metadata did not survive a restart")
	}
	_, err := r.register(sessionRegistration{SessionID: "hook-only", Source: "console", ProjectDirectory: t.TempDir(), HasState: true})
	if err != nil {
		t.Fatal(err)
	}
	restarted := false
	b.restart = func() error { restarted = true; return nil }
	response = httptest.NewRecorder()
	b.handleRestart(response, nil, nil)
	if response.Code != http.StatusAccepted || !restarted {
		t.Fatal("restart failed")
	}
	restored.restoreCatalog(newConversationCatalog(path))
	if len(restored.snapshot(0).Sessions) != 2 {
		t.Fatal("restart lost hook-discovered metadata")
	}
}

func TestArchivePersistsAcrossRestartWithoutStoppingSession(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conversation-catalog.json")
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(path))
	s, err := r.register(sessionRegistration{SessionID: "archive-me", ProjectDirectory: t.TempDir(), Source: "console", HasState: true, ThreadID: "thread-a", Connected: true, TurnInProgress: true})
	if err != nil {
		t.Fatal(err)
	}
	s.automaticName = "Keep this name"
	archived := true
	if err := r.persistSession(s.id, &archived); err != nil {
		t.Fatal(err)
	}
	if !s.hub.snapshot(0).TurnInProgress || !r.snapshot(0).Sessions[0].Archived {
		t.Fatal("archive must preserve the running task")
	}
	info, _ := os.Stat(path)
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("metadata permissions: %o", info.Mode().Perm())
	}
	restored := newBrokerRegistry()
	restored.restoreCatalog(newConversationCatalog(path))
	summary := restored.snapshot(0).Sessions[0]
	if !summary.Archived || summary.ThreadID != "thread-a" || summary.DisplayName != "Keep this name" {
		t.Fatalf("archive lost metadata: %#v", summary)
	}
	if summary.CanPrompt || summary.Connected {
		t.Fatal("restored metadata cannot invent a connected executor")
	}
	archived = false
	if err := restored.persistSession(s.id, &archived); err != nil {
		t.Fatal(err)
	}
	third := newBrokerRegistry()
	third.restoreCatalog(newConversationCatalog(path))
	if third.snapshot(0).Sessions[0].Archived {
		t.Fatal("unarchive was not persisted")
	}
}

func TestArchiveWriteFailureKeepsThePreviousState(t *testing.T) {
	r := newBrokerRegistry()
	path := filepath.Join(t.TempDir(), "a-file")
	if err := os.WriteFile(path, []byte("occupied"), 0o600); err != nil {
		t.Fatal(err)
	}
	r.restoreCatalog(newConversationCatalog(filepath.Join(path, "catalog.json")))
	s, _ := r.register(sessionRegistration{SessionID: "keep-active", ProjectDirectory: t.TempDir(), Source: "console"})
	archived := true
	if err := r.persistSession(s.id, &archived); err == nil {
		t.Fatal("expected persistence failure")
	}
	if r.snapshot(0).Sessions[0].Archived {
		t.Fatal("failed write changed archive state")
	}
}

func TestArchiveEndpointRequiresSignedBooleanAndPublishesChange(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("a", 32)
	b := newBrokerServer(token, manager)
	if _, err := b.registry.register(sessionRegistration{SessionID: "archive", ProjectDirectory: t.TempDir(), Source: "proxy", CallbackURL: "http://127.0.0.1:12345", CallbackSecret: strings.Repeat("s", 32)}); err != nil {
		t.Fatal(err)
	}
	path := "/api/v2/sessions/archive/archive"
	w := httptest.NewRecorder()
	b.externalHandler().ServeHTTP(w, httptest.NewRequest(http.MethodPost, path, strings.NewReader(`{"archived":true}`)))
	if w.Code != 401 {
		t.Fatalf("unsigned archive accepted: %d", w.Code)
	}
	for i, body := range []string{`{"archived":"yes"}`, `{"archived":true}`, `{"archived":false}`} {
		w = httptest.NewRecorder()
		b.externalHandler().ServeHTTP(w, makeSignedRequestForPath(token, []string{"bad", "archive", "restore"}[i], path, []byte(body)))
		expected := 200
		if i == 0 {
			expected = 400
		}
		if w.Code != expected {
			t.Fatalf("request %s: %d %s", body, w.Code, w.Body.String())
		}
	}
	events := b.registry.snapshot(0).Events
	if events[len(events)-1].Kind != "conversation_archive_changed" {
		t.Fatal("missing synchronization event")
	}
}

func TestCreateConversationUsesExistingDaemonAndNoImplicitPrompt(t *testing.T) {
	c, f := startFakeConsole(t)
	path := filepath.Join(t.TempDir(), "catalog.json")
	c.registry.restoreCatalog(newConversationCatalog(path))
	id, err := c.createConversation(context.Background(), f.dir, "From the phone")
	if err != nil {
		t.Fatal(err)
	}
	if id != "created-thread" {
		t.Fatal(id)
	}
	params := decodeObject(nextConsoleRequest(t, f, "thread/start").Params)
	if len(params) != 1 || params["cwd"] != f.dir {
		t.Fatalf("creation changed Codex policy: %#v", params)
	}
	s, ok := c.registry.session(id)
	if !ok || !s.managed || s.console != c || !s.canPrompt || s.displayName != "From the phone" {
		t.Fatal("created conversation cannot be controlled")
	}
	if s.hub.snapshot(0).TurnInProgress {
		t.Fatal("creation started a task")
	}
	for len(f.requests) > 0 {
		if request := <-f.requests; request.Method == "turn/start" {
			t.Fatal("creation sent a prompt")
		}
	}
	restored := newBrokerRegistry()
	restored.restoreCatalog(newConversationCatalog(path))
	if len(restored.snapshot(0).Sessions) != 1 {
		t.Fatal("created conversation not durable")
	}
	data, _ := os.ReadFile(path)
	var records map[string]conversationRecord
	if json.Unmarshal(data, &records) != nil || !records[id].Managed {
		t.Fatal("managed ownership not preserved")
	}
}

func TestNativeTerminalRenameArchiveRestoreAndDeleteStaySynchronized(t *testing.T) {
	c, f := startFakeConsole(t)
	c.registry.restoreCatalog(newConversationCatalog(filepath.Join(t.TempDir(), "catalog.json")))
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	f.send(map[string]any{"method": "thread/name/updated", "params": map[string]any{"threadId": "console-thread", "threadName": "Native name"}})
	waitConsole(t, func() bool { return c.registry.snapshot(0).Sessions[0].DisplayName == "Native name" })
	f.send(map[string]any{"method": "thread/archived", "params": map[string]any{"threadId": "console-thread"}})
	waitConsole(t, func() bool {
		records := c.registry.catalog.Records()
		return len(records) == 1 && records[0].NativeArchived && c.registry.snapshot(0).Sessions[0].Archived
	})
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("u", 32)
	b := newBrokerServer(token, manager)
	b.registry = c.registry
	w := httptest.NewRecorder()
	b.externalHandler().ServeHTTP(w, makeSignedRequestForPath(token, "native-unarchive", "/api/v2/sessions/console-thread/archive", []byte(`{"archived":false}`)))
	if w.Code != 200 {
		t.Fatalf("native restore failed: %d %s", w.Code, w.Body.String())
	}
	summary := c.registry.snapshot(0).Sessions[0]
	if summary.Archived || !summary.CanPrompt {
		t.Fatal("native conversation was not restored")
	}
	nextConsoleRequest(t, f, "thread/unarchive")
	f.send(map[string]any{"method": "thread/deleted", "params": map[string]any{"threadId": "console-thread"}})
	waitConsole(t, func() bool { return len(c.registry.snapshot(0).Sessions) == 0 })
	if len(c.registry.catalog.Records()) != 0 {
		t.Fatal("deleted conversation remains in durable catalog")
	}
}

func TestLocalDesktopAPIRequiresLoopbackAndAuthentication(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("d", 32)
	b := newBrokerServer(token, manager)
	for _, input := range []struct {
		address string
		token   string
		status  int
	}{
		{"127.0.0.1:1234", token, 200}, {"127.0.0.1:1234", "wrong", 401}, {"192.0.2.10:1234", token, 401},
	} {
		r := httptest.NewRequest(http.MethodGet, "/api/v2/snapshot", nil)
		r.RemoteAddr = input.address
		r.Header.Set("Authorization", "Bearer "+input.token)
		w := httptest.NewRecorder()
		b.internalHandler().ServeHTTP(w, r)
		if w.Code != input.status {
			t.Fatalf("desktop API: expected %d, got %d", input.status, w.Code)
		}
	}
}

func TestFavoriteIsSignedDurableAndDoesNotChangeActivity(t *testing.T) {
	dir := t.TempDir()
	manager := newTestSleepManager(filepath.Join(dir, "settings.json"))
	defer manager.Close()
	token := strings.Repeat("a", 32)
	b := newBrokerServer(token, manager)
	catalog := filepath.Join(dir, "catalog.json")
	b.registry.restoreCatalog(newConversationCatalog(catalog))
	s, err := b.registry.register(sessionRegistration{SessionID: "star", ProjectDirectory: dir, Source: "console"})
	if err != nil {
		t.Fatal(err)
	}
	prev := b.registry.snapshot(0).Sessions[0]
	path := "/api/v2/sessions/star/favorite"
	handler := b.externalHandler()
	w := httptest.NewRecorder()
	handler.ServeHTTP(w, httptest.NewRequest(http.MethodPost, path, strings.NewReader(`{"favorite":true}`)))
	if w.Code != 401 {
		t.Fatal("unsigned favorite accepted")
	}
	for i, body := range []string{`{"favorite":"true"}`, `{"favorite":true}`, `{"favorite":false}`} {
		w = httptest.NewRecorder()
		handler.ServeHTTP(w, makeSignedRequestForPath(token, []string{"invalid", "star", "unstar"}[i], path, []byte(body)))
		snap := b.registry.snapshot(0)
		if i == 0 {
			if w.Code != 400 || snap.Sessions[0].Favorite {
				t.Fatal("invalid favorite accepted")
			}
			continue
		}
		if w.Code != 200 || snap.Sessions[0].Favorite != (i == 1) || snap.Events[len(snap.Events)-1].Kind != "conversation_favorite_changed" {
			t.Fatal("missing favorite update", w.Code)
		}
		if i == 1 && !snap.Sessions[0].LastActivity.Equal(prev.LastActivity) {
			t.Fatal("favorite changed activity")
		}
		archived := true
		if err := b.registry.persistSession(s.id, &archived); err != nil {
			t.Fatal(err)
		}
		restored := newBrokerRegistry()
		restored.restoreCatalog(newConversationCatalog(catalog))
		saved := restored.snapshot(0).Sessions[0]
		if saved.Favorite != (i == 1) || !saved.Archived {
			t.Fatal("classification lost")
		}
	}
}

func TestInactivityArchivesOnlyIdleNonFavoritesAfterTwoWeeks(t *testing.T) {
	now := time.Now().UTC()
	cutoff := now.Add(-14 * 24 * time.Hour)
	path := filepath.Join(t.TempDir(), "catalog.json")
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(path))
	for _, id := range []string{"old", "boundary", "recent", "favorite", "busy", "pending", "archived", "unknown"} {
		at := cutoff.Add(-time.Second)
		if id == "boundary" {
			at = cutoff
		}
		if id == "recent" {
			at = now.Add(-time.Hour)
		}
		input := sessionRegistration{SessionID: id, Source: "console", ProjectDirectory: t.TempDir(), HasState: true, LastActivity: at, Connected: true, TurnInProgress: id == "busy"}
		if id == "pending" {
			input.Approvals = []registeredApproval{{Value: approval{ID: "ask"}, RPCID: json.RawMessage("1")}}
		}
		s, err := r.register(input)
		if err != nil {
			t.Fatal(err)
		}
		if id == "unknown" {
			s.lastActivity = time.Time{}
		}
		if id == "favorite" {
			fav := true
			if err := r.persistClassification(id, nil, &fav); err != nil {
				t.Fatal(err)
			}
		}
		if id == "archived" {
			if err := r.archiveManually(id, false); err != nil {
				t.Fatal(err)
			}
		}
		if id == "old" {
			s.hub.setConnected(false)
			s.hub.setConnected(true)
			s.hub.setModel("test", "high")
			s.hub.publish(bridgeEvent{Kind: "activity", Method: "console/sessionStarted"})
			s.hub.publish(bridgeEvent{Kind: "item", Method: "item/completed", Replayed: true, Data: json.RawMessage(`{"item":{"type":"userMessage","content":"history"}}`)})
		}
	}
	seq := r.snapshot(0).LastSequence
	r.archiveInactive(now)
	r.archiveInactive(now)
	snap := r.snapshot(seq)
	if len(snap.Events) != 1 || snap.Events[0].SessionID != "old" || snap.Events[0].Kind != "conversation_archive_changed" {
		t.Fatalf("automatic archive events: %+v", snap.Events)
	}
	for _, s := range snap.Sessions {
		if s.Archived != (s.SessionID == "old" || s.SessionID == "archived") {
			t.Fatalf("unexpected state for %s", s.SessionID)
		}
	}
	restart := newBrokerRegistry()
	restart.restoreCatalog(newConversationCatalog(path))
	old, ok := restart.session("old")
	if !ok || !old.archived || !old.lastActivity.Equal(cutoff.Add(-time.Second)) {
		t.Fatal("archive did not survive restart or changed activity")
	}
	restore := false
	if err := restart.persistSession("old", &restore); err != nil {
		t.Fatal(err)
	}
	restart.archiveInactive(now.Add(time.Minute))
	if old.archived {
		t.Fatal("manual restore immediately archived again")
	}
}

func TestFavoriteNeedsExplicitArchiveConfirmation(t *testing.T) {
	path := filepath.Join(t.TempDir(), "catalog.json")
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(path))
	s, err := r.register(sessionRegistration{SessionID: "favorite", Source: "console", ProjectDirectory: t.TempDir()})
	if err != nil {
		t.Fatal(err)
	}
	fav := true
	if err = r.persistClassification(s.id, nil, &fav); err != nil {
		t.Fatal(err)
	}
	b := &brokerServer{registry: r}
	request := httptest.NewRequest(http.MethodPost, "/", nil)
	request.SetPathValue("session", s.id)
	w := httptest.NewRecorder()
	b.handleArchiveConversation(w, request, []byte(`{"archived":true}`))
	if w.Code != 409 || !s.favorite || s.archived {
		t.Fatal("archived a favorite without consent")
	}
	seq := r.snapshot(0).LastSequence
	w = httptest.NewRecorder()
	b.handleArchiveConversation(w, request, []byte(`{"archived":true,"removeFavorite":true}`))
	if w.Code != 200 || s.favorite || !s.archived {
		t.Fatal("did not archive and remove favorite", w.Body)
	}
	events := r.snapshot(seq).Events
	if len(events) != 2 || events[0].Kind != "conversation_archive_changed" || events[1].Kind != "conversation_favorite_changed" {
		t.Fatal("missing state change")
	}
	saved := newConversationCatalog(path).Records()[0]
	if saved.Favorite || !saved.Archived {
		t.Fatal("classification lost after restart")
	}
}

func TestArchivedConsoleRestoresOnlyOnNewLiveUserInput(t *testing.T) {
	r := newBrokerRegistry()
	s, err := r.register(sessionRegistration{SessionID: "thread", Source: "console", ProjectDirectory: t.TempDir()})
	if err != nil {
		t.Fatal(err)
	}
	user := bridgeEvent{Method: "item/started", Kind: "item", ItemID: "old", Data: json.RawMessage(`{"item":{"type":"userMessage","content":"old"}}`)}
	s.hub.publish(user)
	if err := r.archiveManually(s.id, false); err != nil {
		t.Fatal(err)
	}
	user.Method = "item/completed"
	s.hub.publish(user)
	user.Replayed = true
	user.ItemID = "history"
	s.hub.publish(user)
	s.hub.publish(bridgeEvent{Kind: "item", Method: "item/completed", Data: json.RawMessage(`{"item":{"type":"agentMessage","content":"reply"}}`)})
	s.hub.publish(bridgeEvent{Kind: "turn_completed"})
	if !s.archived {
		t.Fatal("old activity restored the archive")
	}
	seq := r.snapshot(0).LastSequence
	user.Replayed = false
	user.ItemID = "new"
	user.Data = json.RawMessage(`{"item":{"type":"userMessage","content":[{"type":"image"}]}}`)
	s.hub.publish(user)
	if s.archived || r.catalog.Records()[0].Archived {
		t.Fatal("image-only message did not restore")
	}
	if got := r.snapshot(seq).Events; len(got) != 2 || got[1].Kind != "conversation_archive_changed" {
		t.Fatal("restore event missing")
	}
}

func TestArchivedPromptWaitsForSuccessfulDelivery(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	r := c.registry
	b := &brokerServer{registry: r}
	if err := r.archiveManually("console-thread", false); err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/", nil)
	req.SetPathValue("session", "console-thread")
	for _, body := range []string{`{"text":"  "}`, `{"text":"wrong thread","threadId":"another"}`, `{"text":"resume"}`} {
		w := httptest.NewRecorder()
		b.handlePrompt(w, req, []byte(body))
		sent := body == `{"text":"resume"}`
		if (w.Code == 202) != sent || r.snapshot(0).Sessions[0].Archived == sent {
			t.Fatal(body, w.Code, w.Body)
		}
	}
	nextConsoleRequest(t, f, "turn/steer")
	if err := r.archiveManually("console-thread", false); err != nil {
		t.Fatal(err)
	}
	w := httptest.NewRecorder()
	b.handleConsoleHook(w, nil, mustJSON(consoleHookEvent{SessionID: "console-thread", CWD: f.dir, HookEventName: "UserPromptSubmit", Prompt: "follow up"}))
	if w.Code != 200 || r.snapshot(0).Sessions[0].Archived {
		t.Fatal("console hook did not restore archived thread")
	}
}

func TestNativeRestoreEchoDoesNotCommitPendingPrompt(t *testing.T) {
	c, f := startFakeConsole(t)
	if err := c.reconcile(context.Background()); err != nil {
		t.Fatal(err)
	}
	const id = "console-thread"
	star := true
	if err := c.registry.persistClassification(id, nil, &star); err != nil {
		t.Fatal(err)
	}
	f.send(map[string]any{"method": "thread/archived", "params": map[string]any{"threadId": id}})
	waitConsole(t, func() bool { return c.registry.snapshot(0).Sessions[0].Archived })
	b := &brokerServer{registry: c.registry}
	if err := b.resumeArchivedConsole(context.Background(), id); err != nil {
		t.Fatal(err)
	}
	f.send(map[string]any{"method": "thread/unarchived", "params": map[string]any{"threadId": id}})
	f.send(map[string]any{"method": "thread/name/updated", "params": map[string]any{"threadId": id, "threadName": "After echo"}})
	waitConsole(t, func() bool { return c.registry.snapshot(0).Sessions[0].DisplayName == "After echo" })
	s := c.registry.snapshot(0).Sessions[0]
	if !s.Archived || !s.Favorite {
		t.Fatal("native echo restored an archive or removed a favorite without confirmation")
	}
	// A restart after a failed send must preserve the deferred removal,
	// even though the console has already acknowledged thread/unarchive.
	restarted := newBrokerRegistry()
	restarted.restoreCatalog(c.registry.catalog)
	restarted.recordUserPrompt(id, time.Now().UTC())
	s = restarted.snapshot(0).Sessions[0]
	if s.Archived || s.Favorite {
		t.Fatal("successful prompt did not remove the original favorite")
	}
}

func TestTerminalArchiveFavoriteOnRestore(t *testing.T) {
	for _, path := range []string{"terminal", "bridge", "prompt", "starred in archives"} {
		t.Run(path, func(t *testing.T) {
			c, f := startFakeConsole(t)
			catalog := filepath.Join(t.TempDir(), "catalog.json")
			r := c.registry
			r.restoreCatalog(newConversationCatalog(catalog))
			if err := c.reconcile(context.Background()); err != nil {
				t.Fatal(err)
			}
			const id = "console-thread"
			setFavorite := func(value bool) {
				t.Helper()
				if err := r.persistClassification(id, nil, &value); err != nil {
					t.Fatal(err)
				}
			}
			setFavorite(true)
			f.send(map[string]any{"method": "thread/archived", "params": map[string]any{"threadId": id}})
			waitConsole(t, func() bool { return r.snapshot(0).Sessions[0].Archived })
			if !r.snapshot(0).Sessions[0].Favorite {
				t.Fatal("star removed before restore")
			}
			keep := path == "starred in archives"
			if keep {
				setFavorite(false)
				setFavorite(true)
			}
			seq := r.snapshot(0).LastSequence
			switch path {
			case "terminal":
				f.send(map[string]any{"method": "thread/unarchived", "params": map[string]any{"threadId": id}})
				waitConsole(t, func() bool {
					for _, e := range r.snapshot(seq).Events {
						if e.Kind == "conversation_favorite_changed" {
							return true
						}
					}
					return false
				})
			case "bridge":
				b := &brokerServer{registry: r}
				req := httptest.NewRequest(http.MethodPost, "/", nil)
				req.SetPathValue("session", id)
				w := httptest.NewRecorder()
				b.handleArchiveConversation(w, req, []byte(`{"archived":false}`))
				if w.Code != 200 {
					t.Fatal(w.Code, w.Body)
				}
			default:
				r.recordUserPrompt(id, time.Now().UTC())
			}
			got := r.snapshot(seq)
			if s := got.Sessions[0]; s.Archived || s.Favorite != keep {
				t.Fatalf("unexpected restored state: archived=%v favorite=%v", s.Archived, s.Favorite)
			}
			saved := newConversationCatalog(catalog).Records()[0]
			if saved.Archived || saved.NativeArchived || saved.Favorite != keep || saved.ClearFavoriteOnRestore != nil {
				t.Fatal("incorrect durable classification after restore")
			}
			var removals int
			for _, e := range got.Events {
				if e.Kind == "conversation_favorite_changed" && string(e.Data) == `{"favorite":false}` {
					removals++
				}
			}
			if (keep && removals != 0) || (!keep && removals != 1) {
				t.Fatalf("unexpected number of star removals: %d", removals)
			}
			setFavorite(true)
			r.recordUserPrompt(id, time.Now().UTC())
			if !r.snapshot(0).Sessions[0].Favorite {
				t.Fatal("a later prompt removed a new star")
			}
		})
	}
}

func TestLegacyNativeFavoriteIsClearedOnlyOnSuccessfulRestore(t *testing.T) {
	path := filepath.Join(t.TempDir(), "catalog.json")
	const id = "legacy"
	catalog := newConversationCatalog(path)
	err := catalog.Set(conversationRecord{SessionID: id, Source: "console", ProjectDirectory: t.TempDir(), Archived: true, NativeArchived: true, Favorite: true})
	if err != nil {
		t.Fatal(err)
	}
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(path))
	seq := r.snapshot(0).LastSequence
	// A failed catalog write cannot announce either part of the change.
	r.catalog.loadErr = os.ErrPermission
	restore := false
	if err := r.persistSession(id, &restore); err == nil {
		t.Fatal("expected write error")
	}
	if snap := r.snapshot(seq); !snap.Sessions[0].Favorite || !snap.Sessions[0].Archived || len(snap.Events) != 0 {
		t.Fatal("partial restore after failed write")
	}
	r.catalog.loadErr = nil
	if err := r.persistSession(id, &restore); err != nil {
		t.Fatal(err)
	}
	if saved := newConversationCatalog(path).Records()[0]; saved.Archived || saved.Favorite || saved.NativeArchived {
		t.Fatal("legacy terminal star survived restore")
	}
}

func TestArchiveScheduleWaitsForStartupThenRunsHourly(t *testing.T) {
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", t.TempDir())
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		r := newBrokerRegistry()
		s, err := r.register(sessionRegistration{SessionID: "schedule", Source: "console", ProjectDirectory: "project", LastActivity: time.Now().Add(-15 * 24 * time.Hour)})
		if err != nil {
			t.Fatal(err)
		}
		s.source = "intellij"
		archived := func() bool { r.mu.RLock(); defer r.mu.RUnlock(); return s.archived }
		go (&brokerServer{registry: r}).monitorInactivity(ctx)
		synctest.Wait()
		time.Sleep(59 * time.Second)
		synctest.Wait()
		if archived() {
			t.Fatal("archived before startup grace period")
		}
		time.Sleep(time.Second)
		synctest.Wait()
		if !archived() {
			t.Fatal("missing initial check")
		}
		r.mu.Lock()
		s.archived = false
		r.mu.Unlock()
		time.Sleep(time.Hour - time.Second)
		synctest.Wait()
		if archived() {
			t.Fatal("repeated check before an hour")
		}
		time.Sleep(time.Second)
		synctest.Wait()
		if !archived() {
			t.Fatal("missing hourly check")
		}
	})
}

func TestArchiveUsesLocalTurnDatesInsteadOfMetadata(t *testing.T) {
	home := t.TempDir()
	t.Setenv("CODEX_HOME", home)
	dir := filepath.Join(home, "sessions", "2026", "11", "06")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC()
	old := now.Add(-14*24*time.Hour - 4*time.Hour)
	recent := now.Add(-time.Hour)
	line := func(at time.Time, kind string) string {
		return string(mustJSON(map[string]any{"timestamp": at, "type": "event_msg", "payload": map[string]string{"type": kind}})) + "\n"
	}
	write := func(id, text string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, "rollout-2026-11-06T14-59-00-"+id+".jsonl"), []byte(text), 0600); err != nil {
			t.Fatal(err)
		}
	}
	path := filepath.Join(home, "catalog.json")
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(path))
	for _, id := range []string{"stale", "offline", "fresh", "unreadable", "starred", "empty"} {
		at := now
		history := line(old, "task_complete") + line(now, "thread_settings_applied")
		switch id {
		case "offline":
			at = old
			history = string(mustJSON(map[string]any{"timestamp": recent, "type": "response_item", "payload": map[string]string{"type": "message", "role": "user"}})) + "\n" + line(now, "thread_settings_applied")
		case "empty":
			history = string(mustJSON(map[string]any{"type": "session_meta", "timestamp": old})) + "\n" + line(now, "thread_settings_applied")
		case "unreadable":
			at = old
			history = line(old, "task_complete") + "{"
		}
		write(id, history)
		s, err := r.register(sessionRegistration{SessionID: id, Source: "console", ProjectDirectory: home, LastActivity: at})
		if err != nil {
			t.Fatal(err)
		}
		if id == "fresh" {
			r.recordUserPrompt(id, now)
		}
		if id == "starred" {
			s.favorite = true
		}
	}
	r.archiveInactive(now)
	for _, s := range r.snapshot(0).Sessions {
		if s.Archived != (s.SessionID == "stale" || s.SessionID == "empty") {
			t.Fatalf("wrong archive classification for %s", s.SessionID)
		}
		switch s.SessionID {
		case "stale", "starred":
			if !s.LastActivity.Equal(old) {
				t.Fatal("settings update counted as activity")
			}
		case "offline":
			if !s.LastActivity.Equal(recent) {
				t.Fatal("missed offline prompt")
			}
		case "fresh":
			if !s.LastActivity.Equal(now) {
				t.Fatal("history overwrote fresh prompt")
			}
		}
	}
	restored := newBrokerRegistry()
	restored.restoreCatalog(newConversationCatalog(path))
	s, _ := restored.session("stale")
	if s == nil || !s.archived || !s.lastActivity.Equal(old) {
		t.Fatal("corrected activity not durable")
	}
	unarchive := false
	if err := restored.persistSession(s.id, &unarchive); err != nil {
		t.Fatal(err)
	}
	again := newBrokerRegistry()
	again.restoreCatalog(newConversationCatalog(path))
	again.archiveInactive(now.Add(time.Hour))
	s, _ = again.session("stale")
	if s.archived || !s.lastActivity.After(old) {
		t.Fatal("old history undid a manual restore")
	}
}
