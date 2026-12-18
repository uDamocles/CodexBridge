package main

import (
	"context"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestHistoryIndexAndExplicitResume(t *testing.T) {
	c, f := startFakeConsole(t)
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", t.TempDir())
	t.Setenv("CODEX_BRIDGE_CONSOLE_SOCKET", c.socketPath)
	root, err := canonicalFolder(filepath.Dir(f.dir))
	if err != nil {
		t.Fatal(err)
	}
	f.mu.Lock()
	f.active = false
	f.dir, err = canonicalFolder(f.dir)
	dir := f.dir
	f.mu.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	if err = saveProjectRoots([]string{root}); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	entries, err := readHistoryIndex(ctx, c, []string{root})
	if err != nil || len(entries) != 2 || entries[0].ID != "recent" || entries[1].Name != "Saved" {
		t.Fatal(entries, err)
	}
	for range 2 {
		params := decodeObject(nextConsoleRequest(t, f, "thread/list").Params)
		if params["useStateDbOnly"] != true {
			t.Fatal("unexpected rollout scan")
		}
	}
	if len(c.registry.snapshot(0).Sessions) != 0 {
		t.Fatal("listing reactivated threads")
	}
	if err = c.join(ctx, "stored"); err != nil {
		t.Fatal(err)
	}
	if _, ok := c.registry.session("stored"); ok {
		t.Fatal("automatic resume")
	}
	token := strings.Repeat("x", 32)
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	b := newBrokerServer(token, manager)
	b.registry = c.registry
	b.history.entries = entries
	handler := b.externalHandler()
	call := func(path, nonce, body string, status int) string {
		t.Helper()
		req := makeSignedRequestForPath(token, nonce, "/api/v2/"+path, []byte(body))
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, req)
		if w.Code != status {
			t.Fatalf("%s %d: %s", path, w.Code, w.Body.String())
		}
		return w.Body.String()
	}
	call("history/resume", "excluded", `{"id":"other"}`, 404)
	resp := call("history/resume", "resume", `{"id":"stored"}`, 200)
	if !strings.Contains(resp, "stored") || c.registry.liveOwner("stored") != "stored" {
		t.Fatal(resp)
	}
	nextConsoleRequest(t, f, "thread/resume")
	call("history/resume", "repeat", `{"id":"stored"}`, 200)
	for len(f.requests) > 0 {
		if (<-f.requests).Method == "thread/resume" {
			t.Fatal("double resume")
		}
	}
	_, err = c.registry.register(sessionRegistration{SessionID: "proxy", ProjectDirectory: dir, Source: "intellij", ThreadID: "recent", HasState: true, Connected: true, CallbackSecret: token, CallbackURL: "http://127.0.0.1:1234"})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(call("history/resume", "ide", `{"id":"recent"}`, 200), "proxy") {
		t.Fatal("live IDE ignored")
	}
	before := c.registry.snapshot(0).LastSequence
	var page struct {
		Events []bridgeEvent
		Cursor string
	}
	if err = json.Unmarshal([]byte(call("sessions/stored/earlier", "older", "{}", 200)), &page); err != nil || page.Cursor != "past" || len(page.Events) == 0 || !page.Events[0].Replayed {
		t.Fatal(err, page.Cursor, len(page.Events))
	}
	if c.registry.snapshot(0).LastSequence != before {
		t.Fatal("reading replayed events to all clients")
	}
	if err = saveProjectRoots([]string{}); err != nil {
		t.Fatal(err)
	}
	call("history/resume", "removed", `{"id":"stored"}`, 404)
	if archiveDays() != 14 {
		t.Fatal("default delay")
	}
	call("settings/archive-days", "disable", `{"days":0}`, 200)
	if archiveDays() != 0 {
		t.Fatal("disable")
	}
	c.registry.archiveInactive(time.Now().Add(1000 * time.Hour))
	if c.registry.snapshot(0).Sessions[0].Archived {
		t.Fatal("disabled archive")
	}
	call("settings/archive-days", "invalid", `{"days":-1}`, 400)
	call("settings/archive-days", "month", `{"days":30}`, 200)
	if archiveDays() != 30 {
		t.Fatal("delay")
	}
}

func TestIndexedArchivePolicyAndRestore(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", dir)
	t.Setenv("CODEX_HOME", dir)
	now := time.Now().UTC().Truncate(time.Second)
	catalog := filepath.Join(dir, "catalog.json")
	r := newBrokerRegistry()
	r.restoreCatalog(newConversationCatalog(catalog))
	b := &brokerServer{registry: r}
	for _, id := range []string{"old", "star", "same", "pending", "boundary", "recent", "unknown"} {
		at := now.Add(-15 * 24 * time.Hour).Unix()
		switch id {
		case "recent":
			at = now.Unix()
		case "unknown":
			at = 0
		case "boundary":
			at = now.Add(-14 * 24 * time.Hour).Unix()
		}
		b.history.entries = append(b.history.entries, historyEntry{ID: id, Directory: dir, Updated: at, busy: id == "pending"})
	}
	_, err := r.register(sessionRegistration{SessionID: "proxy", ThreadID: "same", CallbackURL: "http://127.0.0.1:1234", CallbackSecret: strings.Repeat("x", 32), ProjectDirectory: dir, HasState: true, TurnInProgress: true})
	if err != nil {
		t.Fatal(err)
	}
	yes, no := true, false
	if ok, err := b.classifyHistory("star", nil, &yes, false); !ok || err != nil {
		t.Fatal(err)
	}
	if n, err := b.runArchive(now, false); n != 1 || err != nil {
		t.Fatal(n, err)
	}
	if !r.catalog.lookup("old").Archived || len(r.sessions) != 1 {
		t.Fatal("indexed archive created a session or missed eligible thread")
	}
	if n, err := b.runArchive(now, false); n != 0 || err != nil {
		t.Fatal(n, err)
	}
	if _, err := b.classifyHistory("star", &yes, nil, false); err != errFavoriteConfirmation {
		t.Fatal("missing confirmation")
	}
	if _, err := b.classifyHistory("star", &yes, nil, true); err != nil || r.catalog.lookup("star").Favorite {
		t.Fatal("favorite not removed")
	}
	if _, err := b.classifyHistory("old", &no, nil, false); err != nil {
		t.Fatal(err)
	}
	r2 := newBrokerRegistry()
	r2.restoreCatalog(newConversationCatalog(catalog))
	if len(r2.sessions) != 0 {
		t.Fatal("index became live on restart")
	}
	b.registry = r2
	b.history.entries = b.history.entries[:2]
	if n, err := b.runArchive(now.Add(time.Hour), false); n != 0 || err != nil {
		t.Fatal("manual restore lost", n, err)
	}
	if err := saveProjectPreference(archiveSettingsPath(), archivePolicy{"manual", 7}); err != nil {
		t.Fatal(err)
	}
	later := now.Add(8 * 24 * time.Hour)
	if n, err := b.runArchive(later, false); n != 0 || err != nil {
		t.Fatal(n, err)
	}
	if n, err := b.runArchive(later, true); n != 1 || err != nil {
		t.Fatal(n, err)
	}
	if err := saveProjectPreference(archiveSettingsPath(), archivePolicy{"never", 7}); err != nil {
		t.Fatal(err)
	}
	if _, err := b.runArchive(later, true); err == nil {
		t.Fatal("never allowed bulk archive")
	}
	if n, err := b.runArchive(later, false); n != 0 || err != nil {
		t.Fatal(n, err)
	}
	joined, err := r2.register(sessionRegistration{SessionID: "old", Source: "console", ProjectDirectory: dir})
	if err != nil || !joined.archived {
		t.Fatal("opening an archive should not restore it", err)
	}
	r2.recordUserPrompt("old", time.Now())
	if joined.archived || r2.catalog.lookup("old").IndexedOnly {
		t.Fatal("accepted prompt did not restore thread")
	}
}
