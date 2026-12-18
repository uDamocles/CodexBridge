package main

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

const updatePath = "/api/v2/settings/codex-updates"

func testUpdateServer(t *testing.T) (*brokerServer, func(string, string) int) {
	t.Helper()
	t.Setenv("CODEX_BRIDGE_CONSOLE_SOCKET", "")
	dir := t.TempDir()
	sleep := newTestSleepManager(filepath.Join(dir, "settings.json"))
	t.Cleanup(sleep.Close)
	token := strings.Repeat("x", 32)
	b := newBrokerServer(token, sleep)
	b.updates = newCodexUpdates(filepath.Join(dir, "codex-updates.json"), b)
	b.updates.command = func(context.Context, string) ([]byte, error) { t.Fatal("unexpected CLI call"); return nil, nil }
	handler := b.externalHandler()
	return b, func(nonce, body string) int {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, makeSignedRequestForPath(token, nonce, updatePath, []byte(body)))
		return rec.Code
	}
}

func TestUpdateScheduleAndManualRequest(t *testing.T) {
	b, post := testUpdateServer(t)
	u := b.updates
	ctx := context.Background()
	now := time.Now().UTC()
	idle := false
	u.idle = func(context.Context, bool) bool { return idle }
	u.stillIdle = func(bool) bool { return idle }
	calls := 0
	u.command = func(_ context.Context, action string) ([]byte, error) {
		if action == "version" {
			return []byte(`{"status":"running","cliVersion":"2","appServerVersion":"1"}`), nil
		}
		if action != "update" || !idle || u.gate.TryRLock() {
			t.Fatal("unsafe update")
		}
		calls++
		return []byte(`{"status":"noUpdate"}`), nil
	}
	u.tick(ctx, now, true)
	u.tick(ctx, now.Add(time.Minute), false)
	if s := u.snapshot(); s.State != "waiting" || s.Checked != nil || s.CLI != "2" || s.Server != "1" || calls != 0 {
		t.Fatal(s)
	}
	idle = true
	now = now.Add(2 * time.Minute)
	u.tick(ctx, now, false)
	if s := u.snapshot(); calls != 1 || s.State != "current" || !s.Checked.Equal(now) {
		t.Fatal(s)
	}
	restored := newCodexUpdates(u.path, b)
	if restored.due(now.Add(23*time.Hour)) || !restored.due(now.Add(24*time.Hour)) {
		t.Fatal("lost 24-hour schedule")
	}
	u.tick(ctx, now.Add(time.Hour), true)
	if calls != 1 {
		t.Fatal("updated again on restart")
	}
	if post("update-toggle-nonce-01", `{"automatic":false}`) != 202 {
		t.Fatal("toggle failed")
	}
	now = now.Add(25 * time.Hour)
	u.tick(ctx, now, false)
	if calls != 1 || newCodexUpdates(u.path, b).snapshot().Automatic {
		t.Fatal("opt out did not persist")
	}
	if post("update-manual-nonce-01", `{"updateNow":true}`) != 202 {
		t.Fatal("manual request failed")
	}
	u.tick(ctx, now, false)
	if calls != 2 || u.snapshot().Automatic {
		t.Fatal("manual update changed the schedule")
	}
}

func TestUpdateFailsClosedAndAlertsOnce(t *testing.T) {
	b, _ := testUpdateServer(t)
	u := b.updates
	now := time.Now().UTC()
	alerts := 0
	u.publish = func(s codexUpdateStatus, alert bool) {
		if alert {
			alerts++
		}
	}
	u.command = func(_ context.Context, action string) ([]byte, error) {
		if action == "version" {
			return []byte(`{"status":"stopped","cliVersion":"2","managedCodexVersion":"1"}`), nil
		}
		return nil, errors.New("private output")
	}
	u.tick(context.Background(), now, false)
	u.tick(context.Background(), now.Add(time.Minute), false)
	data, err := os.ReadFile(u.path)
	if err != nil || alerts != 1 || u.snapshot().State != "failed" || strings.Contains(string(data), "private output") {
		t.Fatal("failure handling", err, alerts)
	}
	if err = os.WriteFile(u.path, []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	if newCodexUpdates(u.path, b).snapshot().Automatic {
		t.Fatal("corrupt preference enabled automatic updates")
	}
}

func TestUpdateRequiresSignatureAndOneOperation(t *testing.T) {
	b, post := testUpdateServer(t)
	rec := httptest.NewRecorder()
	b.externalHandler().ServeHTTP(rec, httptest.NewRequest(http.MethodPost, updatePath, nil))
	if rec.Code != 401 || post("update-invalid-nonce-01", `{"automatic":true,"updateNow":true}`) != 400 || post("update-invalid-nonce-02", `{}`) != 400 {
		t.Fatal("accepted invalid request")
	}
}

func TestUpdateDefersForLiveWork(t *testing.T) {
	b, _ := testUpdateServer(t)
	ctx := context.Background()
	if b.daemonIdle(ctx, true) {
		t.Fatal("running daemon without a connection")
	}
	c, f := startFakeConsole(t)
	b.registry = c.registry
	if b.daemonIdle(ctx, true) {
		t.Fatal("active unjoined thread")
	}
	f.mu.Lock()
	f.active = false
	f.mu.Unlock()
	if !b.daemonIdle(ctx, true) {
		t.Fatal("idle thread")
	}
	h := newHub(config{})
	b.registry.mu.Lock()
	b.registry.sessions["other"] = &brokerSession{id: "other", hub: h}
	b.registry.mu.Unlock()
	h.turnInProgress = true
	if b.daemonIdle(ctx, true) {
		t.Fatal("live proxy turn")
	}
	h.turnInProgress = false
	h.approvals["pending"] = approval{}
	if b.daemonIdle(ctx, true) {
		t.Fatal("pending approval")
	}
	delete(h.approvals, "pending")
	b.terminals.items["terminal"] = &codexTerminal{done: make(chan struct{})}
	if b.daemonIdle(ctx, true) {
		t.Fatal("open terminal")
	}
}

func TestUpdateVerifiesResultAndPublishes(t *testing.T) {
	for _, tc := range []struct {
		reply, after, state, kind string
	}{
		{"updated", "running", "updated", "codex_update"},
		{"updated", "stopped", "failed", "codex_update_failed"},
		{"unsupported", "running", "unsupported", "codex_update_failed"},
		{"unexpected", "running", "failed", "codex_update_failed"},
	} {
		t.Run(tc.reply+tc.after, func(t *testing.T) {
			b, _ := testUpdateServer(t)
			u := b.updates
			u.idle = func(context.Context, bool) bool { return true }
			u.stillIdle = func(bool) bool { return true }
			updated := false
			u.command = func(_ context.Context, action string) ([]byte, error) {
				if action == "update" {
					updated = true
					return []byte(`{"status":"` + tc.reply + `"}`), nil
				}
				if updated {
					return []byte(`{"status":"` + tc.after + `","cliVersion":"2","appServerVersion":"2"}`), nil
				}
				return []byte(`{"status":"running","cliVersion":"2","appServerVersion":"1"}`), nil
			}
			u.tick(context.Background(), time.Now().UTC(), false)
			events := b.registry.snapshot(0).Events
			if s := u.snapshot(); s.State != tc.state || s.Server != "2" || len(events) != 2 || events[1].Kind != tc.kind {
				t.Fatal(s, events)
			}
		})
	}
}

// Exercise the actual command line. In Codex CLI 0.178.0 --yes is only
// accepted with --from-cli, which is not the stable update channel.
func TestStableUpdateCommand(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("uses a POSIX stub CLI")
	}
	bin := filepath.Join(t.TempDir(), "codex")
	if err := os.WriteFile(bin, []byte(`#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = app-server ] && [ "$2" = daemon ] || exit 2
case "$3" in
version) echo '{"status":"running","cliVersion":"2","appServerVersion":"1"}' ;;
update) echo '{"status":"noUpdate"}' ;;
*) exit 2 ;;
esac
`), 0700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_BRIDGE_TERMINAL_CODEX_BIN", bin)
	for _, action := range []string{"version", "update"} {
		if _, err := daemonCommand(context.Background(), action); err != nil {
			t.Fatal(action, err)
		}
	}
}

func TestUpdateFailureRedaction(t *testing.T) {
	b, _ := testUpdateServer(t)
	u := b.updates
	u.command = func(_ context.Context, action string) ([]byte, error) {
		if action == "version" {
			return []byte(`{"status":"notRunning","cliVersion":"2","managedCodexVersion":"1"}`), nil
		}
		return nil, &exec.ExitError{Stderr: []byte("Error: Failed to synchronize managed preferences: private user path")}
	}
	u.tick(context.Background(), time.Now(), false)
	data, err := os.ReadFile(u.path)
	if err != nil || u.snapshot().Failure != "preferences" || strings.Contains(string(data), "private user path") {
		t.Fatal(err, u.snapshot())
	}
}
