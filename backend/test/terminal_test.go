package main

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func fakeTerminalCLI(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "codex-fixture")
	script := `#!/usr/bin/env python3
import os,sys,tty,fcntl,termios,struct,json
tty.setraw(0)
os.write(1, ('READY '+json.dumps(sys.argv[1:])+'\r\n').encode())
buffer=b''
while True:
    data=os.read(0,4096)
    if not data:break
    buffer+=data
    while b'\r' in buffer:
        line,_,buffer=buffer.partition(b'\r')
        if line==b'/quit':sys.exit(0)
        if line==b'SIZE':
            rows,cols,_,_=struct.unpack('HHHH',fcntl.ioctl(0,termios.TIOCGWINSZ,b'\0'*8))
            os.write(1,('SIZE:%s,%s\r\n'%(cols,rows)).encode())
        else:os.write(1,b'INPUT:'+line+b'\r\n')
`
	if err := os.WriteFile(path, []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	return path
}

func terminalText(t *codexTerminal) string {
	t.mu.Lock()
	defer t.mu.Unlock()
	var text strings.Builder
	for _, frame := range t.frames {
		data, _ := base64.StdEncoding.DecodeString(frame.Data)
		text.Write(data)
	}
	return text.String()
}

func waitTerminal(t *testing.T, item *codexTerminal, expected string) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if strings.Contains(terminalText(item), expected) {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("terminal did not produce %q; output=%q", expected, terminalText(item))
}

func TestTerminalUsesRemoteResumeAndRoutesSlashInputToPTY(t *testing.T) {
	manager := newTerminalManager()
	defer manager.close()
	t.Setenv("CODEX_BRIDGE_TERMINAL_CODEX_BIN", fakeTerminalCLI(t))
	t.Setenv("CODEX_BRIDGE_CONSOLE_SOCKET", filepath.Join(t.TempDir(), "shared.sock"))
	item, err := manager.start("session", "thread-id", config{ProjectDirectory: t.TempDir()}, 80, 24)
	if err != nil {
		t.Fatal(err)
	}
	waitTerminal(t, item, "READY")
	text := terminalText(item)
	if !strings.Contains(text, `"resume", "--remote", "unix://`) || !strings.Contains(text, `"--", "thread-id"`) {
		t.Fatalf("unexpected TUI launch: %s", text)
	}
	if strings.Contains(text, "--sandbox") || strings.Contains(text, "--model") || strings.Contains(text, "--yolo") {
		t.Fatal("terminal must preserve Codex settings")
	}
	if err := item.send(map[string]any{"data": base64.StdEncoding.EncodeToString([]byte("/model\r"))}); err != nil {
		t.Fatal(err)
	}
	waitTerminal(t, item, "INPUT:/model")
	if err := item.send(map[string]any{"cols": 100, "rows": 40}); err != nil {
		t.Fatal(err)
	}
	if err := item.send(map[string]any{"data": base64.StdEncoding.EncodeToString([]byte("SIZE\r"))}); err != nil {
		t.Fatal(err)
	}
	waitTerminal(t, item, "SIZE:100,40")
	if err := item.send(map[string]any{"data": base64.StdEncoding.EncodeToString([]byte("/quit\r"))}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-item.done:
	case <-time.After(5 * time.Second):
		t.Fatal("TUI did not exit")
	}
	item.mu.Lock()
	defer item.mu.Unlock()
	last := item.frames[len(item.frames)-1]
	if last.Exit == nil || *last.Exit != 0 {
		t.Fatalf("missing clean exit: %#v", last)
	}
}

func TestClosingTerminalOnlyDetachesItsTUI(t *testing.T) {
	manager := newTerminalManager()
	defer manager.close()
	t.Setenv("CODEX_BRIDGE_TERMINAL_CODEX_BIN", fakeTerminalCLI(t))
	item, err := manager.start("session", "thread-id", config{ProjectDirectory: t.TempDir()}, 80, 24)
	if err != nil {
		t.Fatal(err)
	}
	waitTerminal(t, item, "READY")
	item.close()
	select {
	case <-item.done:
	case <-time.After(5 * time.Second):
		t.Fatal("terminal host did not clean up")
	}
	if err := item.send(map[string]any{"data": "eA=="}); err == nil {
		t.Fatal("closed terminal accepted input")
	}
}

func TestTerminalRejectsOptionInjectionAndInvalidSizes(t *testing.T) {
	manager := newTerminalManager()
	defer manager.close()
	for _, thread := range []string{"", "--dangerously-bypass-approvals-and-sandbox"} {
		if _, err := manager.start("session", thread, config{}, 80, 24); err == nil {
			t.Fatal("invalid thread accepted")
		}
	}
	if terminalDimensions(0, 24) || terminalDimensions(80, 0) || terminalDimensions(10000, 24) {
		t.Fatal("unbounded terminal size accepted")
	}
}
