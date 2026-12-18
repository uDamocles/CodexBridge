package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestProjectFolders(t *testing.T) {
	home, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", filepath.Join(home, ".config"))
	mkdir := func(rel string) string {
		path := filepath.Join(home, rel)
		if err := os.MkdirAll(path, 0700); err != nil {
			t.Fatal(err)
		}
		return path
	}
	root := mkdir("projects")
	nested := mkdir("projects/sites/demo")
	mkdir("projects/sites/node_modules/dependency/.git")
	mkdir("projects/.private")
	source := mkdir("projects/source/.git")
	if err := os.WriteFile(filepath.Join(filepath.Dir(source), "pubspec.yaml"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	mkdir("projects/source/ios/Runner.xcodeproj")
	custom := mkdir("other")
	mkdir("other/empty")
	if err := os.WriteFile(filepath.Join(nested, ".codex-bridge.json"), []byte(`{"projectName":"Démo"}`), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "private.txt"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	outside := t.TempDir()
	link := filepath.Join(root, "alias")
	symlink := os.Symlink(outside, link) == nil
	manager := newTestSleepManager(filepath.Join(home, "settings.json"))
	defer manager.Close()
	token := strings.Repeat("a", 32)
	handler := newBrokerServer(token, manager).externalHandler()
	n := 0
	call := func(endpoint string, body any, status int) string {
		t.Helper()
		n++
		path := "/api/v2/projects/" + endpoint
		raw, _ := json.Marshal(body)
		req := makeSignedRequestForPath(token, fmt.Sprint(n), path, raw)
		if status == 401 {
			req.Header.Del("Authorization")
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, req)
		if w.Code != status {
			t.Fatalf("%s got %d: %s", endpoint, w.Code, w.Body.String())
		}
		return w.Body.String()
	}
	for _, route := range []string{"roots", "scan", "browse"} {
		call(route, struct{}{}, 401)
	}
	if !strings.Contains(call("roots", struct{}{}, 200), "projects") {
		t.Fatal("missing default")
	}
	var got projectScan
	if json.Unmarshal([]byte(call("scan", struct{}{}, 200)), &got) != nil || len(got.Projects) != 2 || got.Partial {
		t.Fatalf("bad scan: %+v", got)
	}
	if got.Projects[0].Name != "sites" || got.Projects[1].Name != "source" {
		t.Fatal("only direct directories expected")
	}
	if !inProjectRoots(nested, []string{root}) || inProjectRoots(root+"-other", []string{root}) {
		t.Fatal("conversation scope must include descendants only")
	}
	deeper := scanFolders(context.Background(), []string{filepath.Dir(nested)})
	if len(deeper.Projects) != 2 || deeper.Projects[0].Path != nested {
		t.Fatal("explicit nested root missing")
	}
	browse := func(path string, status int) string { return call("browse", map[string]string{"path": path}, status) }
	if s := browse(root, 200); !strings.Contains(s, "sites") || strings.Contains(s, ".private") || strings.Contains(s, "private.txt") || strings.Contains(s, "alias") {
		t.Fatal(s)
	}
	browse(outside, 403)
	browse(filepath.Join(root, ".private"), 403)
	if symlink {
		browse(link, 403)
	}
	save := func(roots []string, status int) { call("roots", map[string]any{"roots": roots}, status) }
	save([]string{"relative"}, 400)
	save([]string{custom, custom}, 200)
	if !strings.Contains(call("scan", struct{}{}, 200), "empty") {
		t.Fatal("custom root missing")
	}
	if saved, e := projectRoots(); e != nil || len(saved) != 1 || saved[0] != custom {
		t.Fatal(saved, e)
	}
	save([]string{}, 200)
	if roots, e := projectRoots(); e != nil || len(roots) != 0 {
		t.Fatal("defaults restored on empty", roots, e)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if !scanFolders(ctx, []string{root}).Partial {
		t.Fatal("expected cancelled scan")
	}
}
