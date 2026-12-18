package main

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"testing"
)

func TestDoctorHealthChecksIdentityAndRejectsRedirect(t *testing.T) {
	var forwarded atomic.Bool
	other := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { forwarded.Store(true) }))
	defer other.Close()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/internal/healthz" || r.Method != "GET" {
			t.Error("wrong route")
		}
		switch r.Header.Get("Authorization") {
		case "Bearer valid":
			io.WriteString(w, `{"apiVersion":2,"ok":true}`)
		case "Bearer redirect":
			http.Redirect(w, r, other.URL, http.StatusFound)
		default:
			io.WriteString(w, `{"ok":true}`)
		}
	}))
	defer server.Close()
	addr := server.Listener.Addr().String()
	if !doctorHealth(addr, "valid") || doctorHealth(addr, "other") || doctorHealth(addr, "redirect") || forwarded.Load() || doctorHealth("192.0.2.1:8000", "valid") {
		t.Fatal("incorrect health check or unsafe credential forwarding")
	}
}

func TestDoctorNoStartAndOptInGit(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("uses shell fixtures")
	}
	dir := t.TempDir()
	if err := os.Chmod(dir, 0700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_HOME", dir)
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", dir)
	t.Setenv("CODEX_BRIDGE_TOKEN_FILE", "")
	t.Setenv("CODEX_BRIDGE_FIREBASE_CREDENTIALS", "")
	t.Setenv("CODEX_BRIDGE_CONTROL_ADDR", "127.0.0.1:8786")
	t.Setenv("CODEX_BRIDGE_TERMINAL_CODEX_BIN", "")
	t.Setenv("PATH", dir)
	t.Setenv("CODEX_REAL_BIN", filepath.Join(dir, "codex"))
	token := strings.Repeat("S", 40)
	write := func(name, content string, mode os.FileMode) {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(content), mode); err != nil {
			t.Fatal(err)
		}
	}
	write("codex", "#!/bin/sh\nexit 0\n", 0700)
	write("git", "#!/bin/sh\necho called > \"$CODEX_HOME/git-called\"\necho 'Authentication failed "+token+"' >&2\nexit 1\n", 0700)
	write("bridge.token", token, 0600)
	var out bytes.Buffer
	run := func(extra ...string) error {
		out.Reset()
		err := runDoctor(append([]string{"--skip-service"}, extra...), &out)
		if strings.Contains(out.String(), token) {
			t.Fatal("secret disclosed")
		}
		return err
	}
	if err := run(); err != nil || !strings.Contains(out.String(), "[SKIP] Live") || !strings.Contains(out.String(), "[WARN]") {
		t.Fatal(err, out.String())
	}
	for _, name := range []string{"git-called", "wireguard.json"} {
		if _, err := os.Stat(filepath.Join(dir, name)); !os.IsNotExist(err) {
			t.Fatal("unexpected side effect", name)
		}
	}
	if probes, _ := filepath.Glob(filepath.Join(dir, ".bridge-check-*")); len(probes) != 0 {
		t.Fatal("probe left behind")
	}
	if err := run("--git"); err == nil || !strings.Contains(out.String(), "credential manager") {
		t.Fatal(err, out.String())
	}
	write("git", "#!/bin/sh\necho 'Failed to connect to server' >&2\nexit 1\n", 0700)
	if err := run("--git"); err == nil || !strings.Contains(out.String(), "local network access") {
		t.Fatal(err, out.String())
	}
	write("git", "#!/bin/sh\nexit 0\n", 0700)
	if err := run("--git"); err != nil {
		t.Fatal(err, out.String())
	}
	if err := installCodexSilentIntegration(dir, filepath.Join(dir, "bridge"), filepath.Join(dir, "settings.json")); err != nil || !doctorHooks(dir) {
		t.Fatal("installed hooks not recognized", err)
	}
	if err := os.Chmod(filepath.Join(dir, "bridge.token"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := run(); err == nil || !strings.Contains(out.String(), "[FAIL] Readable private") {
		t.Fatal("public token accepted")
	}
}
