//go:build !windows

package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
)

func TestChangedFileReadIsScopedToRecordedChangesAndProject(t *testing.T) {
	root := t.TempDir()
	outside := filepath.Join(t.TempDir(), "private.txt")
	if err := os.WriteFile(outside, []byte("outside"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "file.txt"), []byte("complete current file\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(root, "escape")); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "large"), []byte(strings.Repeat("x", maxChangedFileBytes+1)), 0600); err != nil {
		t.Fatal(err)
	}
	if err := syscall.Mkfifo(filepath.Join(root, "pipe"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "binary"), []byte{0, 255}, 0600); err != nil {
		t.Fatal(err)
	}
	r := newBrokerRegistry()
	s, err := r.register(sessionRegistration{SessionID: "files", Source: "console", ProjectDirectory: root, HasState: true})
	if err != nil {
		t.Fatal(err)
	}
	changes := []any{}
	for _, path := range []string{"file.txt", "escape", "large", outside, "missing.txt", "pipe", "binary"} {
		changes = append(changes, map[string]any{"path": path, "kind": "update", "diff": "@@ -1 +1 @@\n-old\n+new"})
	}
	s.hub.publish(bridgeEvent{Data: mustJSON(map[string]any{"item": map[string]any{"id": "change", "changes": changes}})})
	b := &brokerServer{registry: r}
	for _, test := range []struct {
		path, item string
		code       int
	}{
		{"file.txt", "change", 200}, {"unrecorded.txt", "change", 403}, {"file.txt", "cached-before-restart", 200},
		{outside, "cached-before-restart", 403}, {"escape", "cached-before-restart", 404},
		{"escape", "change", 404}, {outside, "change", 403}, {"large", "change", 413}, {"missing.txt", "change", 404},
		{"pipe", "change", 400}, {"binary", "change", 415},
	} {
		t.Run(test.path, func(t *testing.T) {
			request := httptest.NewRequest("POST", "/", nil)
			request.SetPathValue("session", "files")
			response := httptest.NewRecorder()
			b.handleChangedFileRead(response, request, mustJSON(map[string]any{"itemId": test.item, "path": test.path}))
			if response.Code != test.code {
				t.Fatalf("got %d, want %d", response.Code, test.code)
			}
			if response.Code == http.StatusOK {
				var result map[string]string
				if json.Unmarshal(response.Body.Bytes(), &result) != nil || result["content"] != "complete current file\n" {
					t.Fatal("full file content was not returned")
				}
			}
		})
	}
}
