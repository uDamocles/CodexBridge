package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/jpeg"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type flushRecorder struct {
	*httptest.ResponseRecorder
	flushed chan struct{}
	once    sync.Once
}

type roundTripFunc func(*http.Request) (*http.Response, error)

func (function roundTripFunc) RoundTrip(request *http.Request) (*http.Response, error) {
	return function(request)
}

func (r *flushRecorder) Flush() {
	r.ResponseRecorder.Flush()
	r.once.Do(func() { close(r.flushed) })
}

func TestPromptImageBecomesTemporaryLocalCodexInput(t *testing.T) {
	png := []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 0}
	input := promptRequest{Image: &promptImage{Data: base64.StdEncoding.EncodeToString(png)}}

	items, cleanup, err := input.localInput()
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0]["type"] != "localImage" {
		t.Fatalf("unexpected Codex input: %#v", items)
	}
	path, _ := items[0]["path"].(string)
	stored, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(stored) != string(png) {
		t.Fatal("temporary image bytes were changed")
	}
	cleanup()
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatalf("temporary image was not removed: %v", err)
	}
}

func TestPromptAcceptsImageWithoutTextAndRejectsNonImage(t *testing.T) {
	imageOnly := promptRequest{Image: &promptImage{Data: base64.StdEncoding.EncodeToString([]byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0})}}
	if !imageOnly.valid() {
		t.Fatal("an image-only prompt should be valid")
	}
	if _, _, err := (promptRequest{Image: &promptImage{Data: base64.StdEncoding.EncodeToString([]byte("not an image"))}}).localInput(); err == nil {
		t.Fatal("expected a non-image payload to be rejected")
	}
}

func TestBrokerPromptForwardsAReadableLocalImageAndCleansItUp(t *testing.T) {
	token := strings.Repeat("t", 32)
	callbackSecret := strings.Repeat("c", 32)
	paths := make(chan string, 1)
	client := &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.Header.Get("Authorization") != "Bearer "+callbackSecret {
			t.Fatal("callback request was not authenticated")
		}
		body, err := io.ReadAll(request.Body)
		if err != nil {
			t.Fatal(err)
		}
		var command proxyCommand
		if err := json.Unmarshal(body, &command); err != nil {
			t.Fatal(err)
		}
		if command.Action != "prompt" || command.ImagePath == "" {
			t.Fatalf("unexpected callback command: %#v", command)
		}
		if _, err := os.Stat(command.ImagePath); err != nil {
			t.Fatalf("image is not readable during callback: %v", err)
		}
		paths <- command.ImagePath
		return &http.Response{
			StatusCode: http.StatusOK,
			Header:     make(http.Header),
			Body:       io.NopCloser(strings.NewReader(`{"accepted":true}`)),
		}, nil
	})}

	broker := &brokerServer{
		registry: newBrokerRegistry(),
		auth:     newAuthenticator(token),
		client:   client,
	}
	_, err := broker.registry.register(sessionRegistration{
		SessionID:        "session-image",
		ProjectID:        "project",
		ProjectName:      "Project",
		ProjectDirectory: t.TempDir(),
		CallbackURL:      "http://127.0.0.1:12345",
		CallbackSecret:   callbackSecret,
		ProtocolVersion:  2,
	})
	if err != nil {
		t.Fatal(err)
	}
	var picture bytes.Buffer
	if err := png.Encode(&picture, image.NewRGBA(image.Rect(0, 0, 640, 320))); err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(promptRequest{
		Text:  "Analyse cette capture",
		Image: &promptImage{Data: base64.StdEncoding.EncodeToString(picture.Bytes())},
	})
	path := "/api/v2/sessions/session-image/prompts"
	request := makeSignedRequestForPath(token, "image-prompt", path, body)
	recorder := httptest.NewRecorder()
	broker.externalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusAccepted {
		t.Fatalf("unexpected response %d: %s", recorder.Code, recorder.Body.String())
	}
	temporaryPath := <-paths
	if _, err := os.Stat(temporaryPath); !os.IsNotExist(err) {
		t.Fatalf("temporary image was not removed after callback: %v", err)
	}
	for _, session := range []string{"session-image", "another"} {
		broker.registry.publish(session, bridgeEvent{Method: "item/completed", Data: mustJSON(map[string]any{
			"item": map[string]any{"type": "userMessage", "content": []any{map[string]any{"type": "localImage", "path": temporaryPath}}},
		})})
		events := broker.registry.snapshot(0).Events
		data := events[len(events)-1].Data
		if bytes.Contains(data, []byte(temporaryPath)) {
			t.Fatal("temporary path leaked into timeline")
		}
		part := decodeObject(data)["item"].(map[string]any)["content"].([]any)[0].(map[string]any)
		encoded, _ := part["thumbnail"].(string)
		if session != "session-image" {
			if encoded != "" {
				t.Fatal("thumbnail leaked across sessions")
			}
			continue
		}
		raw, err := base64.StdEncoding.DecodeString(encoded)
		if err != nil {
			t.Fatal(err)
		}
		cfg, err := jpeg.DecodeConfig(bytes.NewReader(raw))
		if err != nil || cfg.Width != 192 || cfg.Height != 96 {
			t.Fatalf("unexpected preview: %+v %v", cfg, err)
		}
	}

}

func TestBrokerRejectsAnImageForALegacyConversation(t *testing.T) {
	token := strings.Repeat("t", 32)
	broker := &brokerServer{
		registry: newBrokerRegistry(),
		auth:     newAuthenticator(token),
		client:   &http.Client{},
	}
	_, err := broker.registry.register(sessionRegistration{
		SessionID:        "legacy-session",
		ProjectID:        "project",
		ProjectName:      "Project",
		ProjectDirectory: t.TempDir(),
		CallbackURL:      "http://127.0.0.1:12345",
		CallbackSecret:   strings.Repeat("c", 32),
	})
	if err != nil {
		t.Fatal(err)
	}
	png := []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 0}
	body, _ := json.Marshal(promptRequest{Image: &promptImage{Data: base64.StdEncoding.EncodeToString(png)}})
	path := "/api/v2/sessions/legacy-session/prompts"
	request := makeSignedRequestForPath(token, "legacy-image", path, body)
	recorder := httptest.NewRecorder()
	broker.externalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusConflict || !strings.Contains(recorder.Body.String(), "Reconnectez") {
		t.Fatalf("unexpected response %d: %s", recorder.Code, recorder.Body.String())
	}
}

func TestEventsFlushesHeadersImmediately(t *testing.T) {
	cfg := config{
		ProjectID:        "test",
		ProjectName:      "Test",
		ProjectDirectory: t.TempDir(),
	}
	h := newHub(cfg)
	api := newAPIServer(cfg, h, newProxy(h))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	request := httptest.NewRequest(http.MethodGet, "/api/v1/events", nil).WithContext(ctx)
	recorder := &flushRecorder{
		ResponseRecorder: httptest.NewRecorder(),
		flushed:          make(chan struct{}),
	}
	done := make(chan struct{})
	go func() {
		api.handleEvents(recorder, request, nil)
		close(done)
	}()

	select {
	case <-recorder.flushed:
	case <-time.After(time.Second):
		t.Fatal("SSE headers were not flushed immediately")
	}
	cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("SSE handler did not stop after cancellation")
	}

	if recorder.Code != http.StatusOK {
		t.Fatalf("unexpected status: %d", recorder.Code)
	}
	if contentType := recorder.Header().Get("Content-Type"); contentType != "text/event-stream" {
		t.Fatalf("unexpected content type: %q", contentType)
	}
}

func TestMultipleImageFailureLeavesNoTemporaryFiles(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("TMPDIR", dir)
	t.Setenv("TMP", dir)
	t.Setenv("TEMP", dir)
	first := promptImage{Data: base64.StdEncoding.EncodeToString([]byte("\x89PNG\r\n\x1a\n"))}
	for _, input := range []promptRequest{
		{Images: []promptImage{first, {Data: "invalid"}}},
		{Image: &first, Images: []promptImage{first}},
		{Images: make([]promptImage, maxPromptImages+1)},
		{Images: []promptImage{first, {Data: base64.StdEncoding.EncodeToString(make([]byte, maxPromptImageBytes))}}},
	} {
		if _, _, err := input.localInput(); err == nil {
			t.Fatal("bad batch accepted")
		}
		if files, err := os.ReadDir(dir); err != nil || len(files) != 0 {
			t.Fatalf("temporary files remain: %v %v", files, err)
		}
	}
}

func TestViewedImagePreviewsKeepPathsAndOnlyReadCompletedViews(t *testing.T) {
	project, temp, outside := t.TempDir(), t.TempDir(), t.TempDir()
	t.Setenv("TMPDIR", temp)
	t.Setenv("TMP", temp)
	t.Setenv("TEMP", temp)
	var encoded bytes.Buffer
	if err := png.Encode(&encoded, image.NewRGBA(image.Rect(0, 0, 320, 160))); err != nil {
		t.Fatal(err)
	}
	for _, dir := range []string{project, temp, outside} {
		if err := os.WriteFile(filepath.Join(dir, "view.png"), encoded.Bytes(), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink(filepath.Join(outside, "view.png"), filepath.Join(project, "link.png")); err != nil {
		t.Fatal(err)
	}
	r := newBrokerRegistry()
	s, err := r.register(sessionRegistration{SessionID: "thread", Source: "console", ProjectDirectory: project})
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		path, method string
		preview      bool
	}{
		{"view.png", "item/started", false},
		{"view.png", "item/completed", true},
		{filepath.Join(temp, "view.png"), "item/completed", true},
		{"link.png", "item/completed", false},
		{"absent.png", "item/completed", false},
		{filepath.Join("..", filepath.Base(outside), "view.png"), "item/completed", false},
	} {
		s.hub.recordServerMessage(rpcEnvelope{Method: tc.method, Params: mustJSON(map[string]any{
			"threadId": "thread", "item": map[string]any{"type": "imageView", "id": "view", "path": tc.path},
		})})
		events := r.snapshot(0).Events
		item := decodeObject(events[len(events)-1].Data)["item"].(map[string]any)
		preview := stringValue(item, "thumbnail")
		if item["path"] != tc.path || (preview != "") != tc.preview {
			t.Fatalf("unexpected preview for %s %s", tc.method, tc.path)
		}
		if tc.preview {
			data, err := base64.StdEncoding.DecodeString(preview)
			if err != nil {
				t.Fatal(err)
			}
			cfg, err := jpeg.DecodeConfig(bytes.NewReader(data))
			if err != nil || cfg.Width != 192 || cfg.Height != 96 {
				t.Fatalf("bad preview: %+v %v", cfg, err)
			}
		}
	}
}

func TestOriginalImageRequiresMatchingSessionAndUnchangedImage(t *testing.T) {
	project := t.TempDir()
	var buf bytes.Buffer
	if err := png.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 500, 280))); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(project, "screen.png")
	if err := os.WriteFile(path, buf.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	r := newBrokerRegistry()
	s, err := r.register(sessionRegistration{SessionID: "thread", Source: "console", ProjectDirectory: project})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := r.register(sessionRegistration{SessionID: "other", Source: "console", ProjectDirectory: project}); err != nil {
		t.Fatal(err)
	}
	b := &brokerServer{registry: r}
	read := func(session, ref string, expected int) {
		t.Helper()
		req := httptest.NewRequest("POST", "/", nil)
		req.SetPathValue("session", session)
		w := httptest.NewRecorder()
		b.handleViewedImageRead(w, req, mustJSON(map[string]string{"reference": ref, "path": path}))
		if w.Code != expected {
			t.Fatalf("image response %d, want %d", w.Code, expected)
		}
		if expected == 200 && (!bytes.Equal(w.Body.Bytes(), buf.Bytes()) || w.Header().Get("Content-Type") != "image/png") {
			t.Fatal("expected original PNG")
		}
	}
	ref := imageDigest(buf.Bytes())
	read("thread", "", 400)
	read("thread", ref, 404)
	s.hub.recordServerMessage(rpcEnvelope{Method: "item/completed", Params: mustJSON(map[string]any{
		"threadId": "thread", "item": map[string]any{"type": "imageView", "id": "view", "path": path},
	})})
	events := r.snapshot(0).Events
	item := decodeObject(events[len(events)-1].Data)["item"].(map[string]any)
	if item["imageRef"] != ref {
		t.Fatal("missing image reference")
	}
	read("thread", ref, 200)
	read("other", ref, 404)
	if err := os.WriteFile(path, []byte("replaced"), 0600); err != nil {
		t.Fatal(err)
	}
	read("thread", ref, 404)
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	read("thread", ref, 404)
}
