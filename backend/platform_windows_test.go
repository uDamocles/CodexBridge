package main

import (
	"bufio"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/net/websocket"
)

func TestWindowsPairingSurvivesReinstall(t *testing.T) {
	t.Setenv("CODEX_BRIDGE_TOKEN", "")
	dir := filepath.Join(t.TempDir(), "Host configuration")
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", dir)
	if err := installWindowsHost(); err != nil {
		t.Fatal(err)
	}
	original := hostToken()
	if len(original) != 64 {
		t.Fatal("missing random token")
	}
	if err := installWindowsHost(); err != nil || original != hostToken() {
		t.Fatal("reinstallation replaced pairing", err)
	}
	t.Setenv("CODEX_BRIDGE_CONTROL_ADDR", "192.0.2.1:8786")
	if err := windowsControl("GET", "/internal/healthz"); err == nil || !strings.Contains(err.Error(), "loopback") {
		t.Fatal("non-local controller accepted", err)
	}
}

func TestWindowsHostHealth(t *testing.T) {
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", t.TempDir())
	t.Setenv("CODEX_BRIDGE_TOKEN", strings.Repeat("x", 64))
	sleep := newSleepManager(sleepSettingsPath())
	defer sleep.Close()
	b := newBrokerServer(hostToken(), sleep)
	host := httptest.NewServer(b.internalHandler())
	defer host.Close()
	t.Setenv("CODEX_BRIDGE_CONTROL_ADDR", host.Listener.Addr().String())
	if !windowsHealthy() {
		t.Fatal("host is unavailable")
	}
	t.Setenv("CODEX_BRIDGE_TOKEN", strings.Repeat("y", 64))
	if windowsHealthy() {
		t.Fatal("host accepted a different pairing token")
	}
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(200)
	}))
	defer other.Close()
	t.Setenv("CODEX_BRIDGE_CONTROL_ADDR", other.Listener.Addr().String())
	if windowsHealthy() {
		t.Fatal("unrelated web server accepted as a Bridge")
	}
	other.Close()
	if err := windowsStop(); err != nil {
		t.Fatal("stop should be idempotent", err)
	}
}

func TestWindowsShutdownAuthentication(t *testing.T) {
	token := strings.Repeat("x", 64)
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", t.TempDir())
	sleep := newSleepManager(sleepSettingsPath())
	defer sleep.Close()
	b := newBrokerServer(token, sleep)
	stopped := false
	b.shutdown = func() { stopped = true }
	for _, tc := range []struct {
		remote, auth string
		want         bool
	}{
		{"127.0.0.1:7090", "wrong", false}, {"192.0.2.1:7090", token, false}, {"127.0.0.1:7090", token, true},
	} {
		r := httptest.NewRequest("POST", "/internal/v1/stop", nil)
		r.RemoteAddr = tc.remote
		r.Header.Set("Authorization", "Bearer "+tc.auth)
		w := httptest.NewRecorder()
		b.internalHandler().ServeHTTP(w, r)
		if stopped != tc.want || (w.Code == 202) != tc.want {
			t.Fatal("unexpected shutdown", w.Code)
		}
	}
}

func TestWindowsConsoleTransport(t *testing.T) {
	// Keep the socket name below the Windows AF_UNIX path limit.
	dir, err := os.MkdirTemp("", "cb")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	t.Setenv("CODEX_HOME", dir)
	t.Setenv("CODEX_BRIDGE_CONSOLE_SOCKET", "")
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", t.TempDir())
	path := consoleSocketPath()
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		t.Fatal(err)
	}
	l, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	s := &http.Server{Handler: websocket.Handler(func(ws *websocket.Conn) {
		for {
			var req rpcEnvelope
			if websocket.JSON.Receive(ws, &req) != nil {
				return
			}
			if req.Method == "initialized" {
				continue
			}
			result := map[string]any{}
			if req.Method == "thread/loaded/list" {
				result["data"] = []string{}
			}
			if websocket.JSON.Send(ws, map[string]any{"id": json.RawMessage(req.ID), "result": result}) != nil {
				return
			}
		}
	})}
	defer s.Close()
	go s.Serve(l)
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	c, err := connectConsole(ctx, newBrokerRegistry(), path)
	if err != nil {
		t.Fatal(err)
	}
	defer c.ws.Close()
	if err := c.reconcile(ctx); err != nil {
		t.Fatal(err)
	}
}

func TestConPTYProbe(t *testing.T) {
	if os.Getenv("BRIDGE_TEST_TUI") != "1" {
		return
	}
	fmt.Println("READY-TUI")
	line, _ := bufio.NewReader(os.Stdin).ReadString('\n')
	fmt.Println("GOT-" + strings.TrimSpace(line))
}

func TestWindowsConPTY(t *testing.T) {
	t.Setenv("BRIDGE_TEST_TUI", "1")
	binary, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	term := &codexTerminal{changed: make(chan struct{}), done: make(chan struct{})}
	if err = term.launchConPTY(binary, t.TempDir(), []string{"-test.run=^TestConPTYProbe$"}, 80, 24); err != nil {
		t.Fatal(err)
	}
	defer term.close()
	if err = term.send(map[string]any{"cols": 100, "rows": 40, "data": base64.StdEncoding.EncodeToString([]byte("/status\r"))}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-term.done:
	case <-time.After(15 * time.Second):
		t.Fatal("ConPTY did not exit")
	}
	var output strings.Builder
	for _, f := range term.frames {
		data, _ := base64.StdEncoding.DecodeString(f.Data)
		output.Write(data)
	}
	if !strings.Contains(output.String(), "GOT-/status") {
		t.Fatalf("missing terminal response: %q", output.String())
	}
}
