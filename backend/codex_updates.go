package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Only the host owns this schedule. Clients can request an update but never
// supply an executable, installation channel, version or command arguments.
type codexUpdateStatus struct {
	Automatic bool       `json:"automatic"`
	CLI       string     `json:"cliVersion,omitempty"`
	Server    string     `json:"serverVersion,omitempty"`
	Checked   *time.Time `json:"lastCheck,omitempty"`
	State     string     `json:"state"`
	Failure   string     `json:"failure,omitempty"`
}

type daemonVersion struct {
	Status              string
	CLIVersion          string
	AppServerVersion    string
	ManagedCodexVersion string
}

type codexUpdates struct {
	terminals *terminalManager
	gate      sync.RWMutex
	activity  atomic.Uint64
	mu        sync.Mutex
	status    codexUpdateStatus
	path      string
	wake      chan struct{}
	manual    bool
	checking  bool
	command   func(context.Context, string) ([]byte, error)
	idle      func(context.Context, bool) bool
	stillIdle func(bool) bool
	publish   func(codexUpdateStatus, bool)
}

func newCodexUpdates(path string, b *brokerServer) *codexUpdates {
	u := &codexUpdates{
		terminals: b.terminals, path: path, wake: make(chan struct{}, 1),
		command: daemonCommand, idle: b.daemonIdle, stillIdle: b.locallyIdle, publish: b.publishUpdate,
	}
	u.status.Automatic = true
	if raw, err := os.ReadFile(path); err == nil {
		u.status.Automatic = false
		if json.Unmarshal(raw, &u.status) != nil {
			u.status = codexUpdateStatus{State: "failed"}
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		u.status = codexUpdateStatus{State: "failed"}
	}
	if u.status.State == "waiting" {
		u.status.State = ""
	}
	if u.status.State == "updating" {
		u.status.State = "failed"
	}
	return u
}

func (u *codexUpdates) snapshot() codexUpdateStatus {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.status
}

func (u *codexUpdates) saveLocked() error {
	data, err := json.Marshal(u.status)
	if err != nil {
		return err
	}
	return writePrivateFile(u.path, data)
}

func (b *brokerServer) handleCodexUpdate(w http.ResponseWriter, _ *http.Request, body []byte) {
	var request struct {
		Automatic *bool `json:"automatic"`
		UpdateNow bool  `json:"updateNow"`
	}
	if json.Unmarshal(body, &request) != nil || (request.Automatic != nil) == request.UpdateNow {
		writeError(w, 400, "expected automatic or updateNow")
		return
	}
	u := b.updates
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.status.State == "updating" {
		writeError(w, 409, "update in progress")
		return
	}
	if request.Automatic != nil {
		prev := u.status
		u.status.Automatic = *request.Automatic
		if !u.status.Automatic && u.status.State == "waiting" {
			u.status.State = ""
		}
		if u.saveLocked() != nil {
			u.status = prev
			writeError(w, 500, "cannot save update preference")
			return
		}
		if !u.status.Automatic {
			u.manual = false
		}
	} else {
		u.manual = true
		u.status.Failure = ""
		u.status.State = "waiting"
	}
	u.publish(u.status, false)
	select {
	case u.wake <- struct{}{}:
	default:
	}
	writeJSON(w, 202, u.status)
}

func (b *brokerServer) publishUpdate(s codexUpdateStatus, alert bool) {
	kind := "codex_update"
	if alert {
		kind = "codex_update_failed"
	}
	b.registry.publish("", bridgeEvent{At: time.Now().UTC(), Kind: kind, Data: mustJSON(s)})
	if alert {
		b.push.Enqueue(pushMessage{Priority: "high", CollapseKey: "codex_update_failed", Data: map[string]string{
			"action": "show", "type": "codex_update_failed", "notificationId": strconv.Itoa(pushNotificationID("codex_update", "")),
			"title": "Codex Bridge", "body": "Échec de la mise à jour du serveur Codex. Consultez les préférences.",
		}})
	}
}

func daemonCommand(ctx context.Context, action string) ([]byte, error) {
	// Prefer the standalone CLI to an IDE's bundled proxy binary on Unix.
	cfg := config{}
	if runtime.GOOS != "windows" {
		if home, err := os.UserHomeDir(); err == nil {
			cfg.RealCodexBinary = filepath.Join(home, ".local", "bin", "codex")
		}
	}
	bin, err := codexTerminalBinary(cfg)
	if err != nil {
		return nil, err
	}
	args := []string{"app-server", "daemon", action}
	timeout := 15 * time.Second
	if action == "update" {
		// --yes requires --from-cli, which would pin the local CLI package.
		// The stable channel needs neither flag and does not prompt.
		timeout = 10 * time.Minute
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, args...)
	for _, value := range os.Environ() {
		if !strings.HasPrefix(strings.ToUpper(value), "CODEX_BRIDGE_TOKEN=") {
			cmd.Env = append(cmd.Env, value)
		}
	}
	cmd.WaitDelay = 2 * time.Second
	data, err := cmd.Output()
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return data, err
}

// Do not forward stderr to clients or save it on disk. It may contain local
// paths or private network settings. Only expose known error categories.
func daemonFailure(err error, fallback string) string {
	if errors.Is(err, context.DeadlineExceeded) {
		return "timeout"
	}
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		detail := strings.ToLower(string(exit.Stderr))
		switch {
		case strings.Contains(detail, "failed to synchronize managed preferences"):
			return "preferences"
		case strings.Contains(detail, "usage: codex app-server daemon"):
			return "arguments"
		case strings.Contains(detail, "permission denied"), strings.Contains(detail, "operation not permitted"):
			return "permission"
		case strings.Contains(detail, "installer"):
			return "installer"
		}
	}
	return fallback
}

func (u *codexUpdates) version(ctx context.Context) (daemonVersion, error) {
	var v daemonVersion
	data, err := u.command(ctx, "version")
	if err != nil {
		return v, err
	}
	if json.Unmarshal(data, &v) != nil || v.CLIVersion == "" ||
		(v.Status != "stopped" && v.Status != "notRunning" && (v.Status != "running" || v.AppServerVersion == "")) {
		return v, errors.New("invalid daemon version response")
	}
	return v, nil
}

func (u *codexUpdates) run(ctx context.Context) {
	// On startup refresh local metadata even if the previous check was recent.
	u.tick(ctx, time.Now().UTC(), true)
	retry := time.NewTicker(time.Minute)
	defer retry.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-retry.C:
		case <-u.wake:
		}
		u.tick(ctx, time.Now().UTC(), false)
	}
}

func (u *codexUpdates) due(now time.Time) bool {
	return u.manual || (u.status.Automatic && (u.status.Checked == nil || now.Sub(*u.status.Checked) >= 24*time.Hour || u.status.Checked.After(now)))
}

func (u *codexUpdates) tick(ctx context.Context, now time.Time, startup bool) {
	u.mu.Lock()
	if u.checking || (!startup && !u.due(now)) {
		u.mu.Unlock()
		return
	}
	u.checking = true
	u.mu.Unlock()
	defer func() { u.mu.Lock(); u.checking = false; u.mu.Unlock() }()
	activity := u.activity.Load()
	v, versionErr := u.version(ctx)
	ok := versionErr == nil
	if ctx.Err() != nil {
		return
	}
	u.mu.Lock()
	if ok {
		u.setVersions(v)
	}
	if !u.due(now) {
		u.publish(u.status, false)
		u.mu.Unlock()
		return
	}
	u.mu.Unlock()
	// Give the host time to reconnect and receive outstanding approvals.
	customSocket := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONSOLE_SOCKET")) != ""
	if ok && !customSocket && (startup || !u.idle(ctx, v.Status == "running") || !u.gate.TryLock()) {
		u.wait(now)
		return
	}
	if ok && !customSocket {
		defer u.gate.Unlock()
		if activity != u.activity.Load() || !u.stillIdle(v.Status == "running") {
			u.wait(now)
			return
		}
	}
	u.mu.Lock()
	if ctx.Err() != nil || !u.due(now) {
		u.mu.Unlock()
		return
	}
	wasManual, previousCheck := u.manual, u.status.Checked
	u.manual = false
	u.status.Checked = &now
	u.status.Failure = ""
	if customSocket {
		u.finishLocked("unsupported")
		u.mu.Unlock()
		return
	}
	u.status.State = "updating"
	if !ok {
		u.status.Failure = daemonFailure(versionErr, "version")
		u.finishLocked("failed")
		u.mu.Unlock()
		return
	}
	if u.saveLocked() != nil {
		u.status.Failure = "storage"
		u.finishLocked("failed")
		u.mu.Unlock()
		return
	}
	u.publish(u.status, false)
	u.mu.Unlock()
	// Keep the event streams alive while detaching only Bridge-owned peers.
	// A native client can start a turn even while the Bridge gate is locked.
	peers := u.terminals.suspendForUpdate()
	running := v.Status == "running"
	if len(peers) > 0 && (!waitForTerminals(ctx, peers) || ctx.Err() != nil || !u.idle(ctx, running) || !u.stillIdle(running)) {
		restored := restoreTerminals(peers)
		u.mu.Lock()
		if restored {
			u.manual, u.status.Checked = wasManual, previousCheck
			u.finishLocked("waiting")
		} else {
			u.status.Failure = "terminals"
			u.finishLocked("failed")
		}
		u.mu.Unlock()
		return
	}
	data, err := u.command(ctx, "update")
	var result struct{ Status string }
	state := "failed"
	if err == nil && json.Unmarshal(data, &result) == nil {
		switch result.Status {
		case "updated":
			state = "updated"
		case "noUpdate":
			state = "current"
		case "unsupported":
			state = "unsupported"
		}
	}
	after, afterErr := u.version(ctx)
	restored := restoreTerminals(peers)
	u.mu.Lock()
	if afterErr == nil {
		u.setVersions(after)
	}
	if state == "failed" {
		u.status.Failure = daemonFailure(err, "command")
	} else if state != "unsupported" && (afterErr != nil || v.Status == "running" && after.Status != "running") {
		u.status.Failure = daemonFailure(afterErr, "verification")
		state = "failed"
	}
	if !restored && state != "failed" {
		state = "failed"
		u.status.Failure = "terminals"
	}
	u.finishLocked(state)
	u.mu.Unlock()
}

func (u *codexUpdates) wait(now time.Time) {
	u.mu.Lock()
	if u.due(now) && u.status.State != "waiting" {
		u.status.Failure = ""
		u.status.State = "waiting"
		u.publish(u.status, false)
	}
	u.mu.Unlock()
}

func (u *codexUpdates) finishLocked(state string) {
	u.status.State = state
	if u.saveLocked() != nil {
		u.status.Failure = "storage"
		u.status.State = "failed"
	}
	u.publish(u.status, u.status.State == "failed" || u.status.State == "unsupported")
}

func (u *codexUpdates) setVersions(v daemonVersion) {
	u.status.CLI = v.CLIVersion
	u.status.Server = v.AppServerVersion
	if u.status.Server == "" {
		u.status.Server = v.ManagedCodexVersion
	}
}

func (b *brokerServer) daemonIdle(ctx context.Context, running bool) bool {
	if !b.locallyIdle(running) {
		return false
	}
	if !running {
		return true
	}
	b.registry.mu.RLock()
	c := b.registry.console
	b.registry.mu.RUnlock()
	if c == nil {
		return false
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	if !c.allThreadsIdle(ctx) {
		return false
	}
	b.registry.mu.RLock()
	defer b.registry.mu.RUnlock()
	return b.registry.console == c
}

func (b *brokerServer) locallyIdle(running bool) bool {
	if os.Getenv("CODEX_BRIDGE_CONSOLE_SOCKET") != "" {
		return false
	}
	b.registry.mu.RLock()
	defer b.registry.mu.RUnlock()
	if (b.registry.console != nil) != running {
		return false
	}
	for _, session := range b.registry.sessions {
		h := session.hub
		h.mu.RLock()
		busy := h.turnInProgress || len(h.approvals) > 0
		h.mu.RUnlock()
		if busy {
			return false
		}
	}
	return true
}

// Also check loaded threads that are hidden, archived or not joined by Bridge.
func (c *consoleConnection) allThreadsIdle(ctx context.Context) bool {
	cursor := ""
	for {
		params := map[string]any{"limit": 100}
		if cursor != "" {
			params["cursor"] = cursor
		}
		raw, err := c.rpc.call(ctx, "thread/loaded/list", params)
		var page struct {
			Data       []string
			NextCursor string
		}
		if err != nil || json.Unmarshal(raw, &page) != nil || page.Data == nil {
			return false
		}
		for _, id := range page.Data {
			raw, err = c.rpc.call(ctx, "thread/read", map[string]any{"threadId": id, "includeTurns": false})
			var reply struct{ Thread consoleThread }
			if err != nil || json.Unmarshal(raw, &reply) != nil || reply.Thread.ID != id || reply.Thread.Status.Type != "idle" {
				return false
			}
		}
		if page.NextCursor == "" {
			return true
		}
		if cursor == page.NextCursor || ctx.Err() != nil {
			return false
		}
		cursor = page.NextCursor
	}
}
