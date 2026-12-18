package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image"
	_ "image/gif"
	"image/jpeg"
	_ "image/png"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"golang.org/x/image/draw"
	_ "golang.org/x/image/webp"
)

const (
	maxPromptImages      = 8
	maxPromptImageBytes  = 8 << 20
	maxSignedRequestBody = 12 << 20
)

type apiServer struct {
	cfg   config
	hub   *hub
	proxy *proxy
	auth  *authenticator
}

func newAPIServer(cfg config, h *hub, p *proxy) *apiServer {
	return &apiServer{cfg: cfg, hub: h, proxy: p, auth: newAuthenticator(cfg.Token)}
}

func (a *apiServer) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", a.handleHealth)
	mux.HandleFunc("GET /api/v1/snapshot", a.requireBearer(a.handleSnapshot))
	mux.HandleFunc("GET /api/v1/events", a.requireBearer(a.handleEvents))
	mux.HandleFunc("POST /api/v1/approvals/{id}", a.requireSigned(a.handleApproval))
	mux.HandleFunc("POST /api/v1/prompts", a.requireSigned(a.handlePrompt))
	mux.HandleFunc("POST /api/v1/interrupt", a.requireSigned(a.handleInterrupt))
	return securityHeaders(mux)
}

func (a *apiServer) handleHealth(response http.ResponseWriter, _ *http.Request) {
	writeJSON(response, http.StatusOK, map[string]any{"ok": true})
}

func (a *apiServer) handleSnapshot(response http.ResponseWriter, request *http.Request, _ []byte) {
	since, _ := strconv.ParseInt(request.URL.Query().Get("since"), 10, 64)
	writeJSON(response, http.StatusOK, a.hub.snapshot(since))
}

func (a *apiServer) handleEvents(response http.ResponseWriter, request *http.Request, _ []byte) {
	flusher, ok := response.(http.Flusher)
	if !ok {
		http.Error(response, "streaming unavailable", http.StatusInternalServerError)
		return
	}
	since, _ := strconv.ParseInt(request.URL.Query().Get("since"), 10, 64)
	if header := request.Header.Get("Last-Event-ID"); header != "" {
		if parsed, err := strconv.ParseInt(header, 10, 64); err == nil && parsed > since {
			since = parsed
		}
	}
	response.Header().Set("Content-Type", "text/event-stream")
	response.Header().Set("Cache-Control", "no-cache")
	response.Header().Set("Connection", "keep-alive")
	response.WriteHeader(http.StatusOK)
	flusher.Flush()
	events, unsubscribe := a.hub.subscribe(since)
	defer unsubscribe()
	keepAlive := time.NewTicker(45 * time.Second)
	defer keepAlive.Stop()
	for {
		select {
		case event, open := <-events:
			if !open {
				return
			}
			encoded, _ := json.Marshal(event)
			_, _ = fmt.Fprintf(response, "id: %d\nevent: bridge\ndata: %s\n\n", event.Sequence, encoded)
			flusher.Flush()
		case <-keepAlive.C:
			_, _ = io.WriteString(response, ": keep-alive\n\n")
			flusher.Flush()
		case <-request.Context().Done():
			return
		}
	}
}

type approvalRequest struct {
	Decision          string              `json:"decision"`
	Answers           map[string][]string `json:"answers"`
	Permissions       map[string]any      `json:"permissions"`
	Scope             string              `json:"scope"`
	BiometricVerified bool                `json:"biometricVerified"`
}

func (a *apiServer) handleApproval(response http.ResponseWriter, request *http.Request, body []byte) {
	var input approvalRequest
	if err := json.Unmarshal(body, &input); err != nil {
		writeError(response, http.StatusBadRequest, "invalid JSON")
		return
	}
	if !input.BiometricVerified {
		writeError(response, http.StatusBadRequest, "biometric verification is required")
		return
	}
	pending, ok := a.hub.getApproval(request.PathValue("id"))
	if !ok {
		writeError(response, http.StatusConflict, "approval is no longer pending")
		return
	}

	var result any
	switch pending.Method {
	case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
		if !validDecision(input.Decision) {
			writeError(response, http.StatusBadRequest, "unsupported decision")
			return
		}
		result = map[string]any{"decision": input.Decision}
	case "item/tool/requestUserInput", "tool/requestUserInput":
		answers := make(map[string]any, len(input.Answers))
		for id, values := range input.Answers {
			answers[id] = map[string]any{"answers": values}
		}
		result = map[string]any{"answers": answers}
	case "item/permissions/requestApproval":
		if input.Permissions == nil {
			input.Permissions = map[string]any{}
		}
		if input.Scope != "session" {
			input.Scope = "turn"
		}
		result = map[string]any{"permissions": input.Permissions, "scope": input.Scope}
	default:
		writeError(response, http.StatusBadRequest, "unsupported approval type")
		return
	}
	pending, ok = a.hub.takeApproval(request.PathValue("id"))
	if !ok {
		writeError(response, http.StatusConflict, "approval was already resolved")
		return
	}
	if err := a.proxy.respondToApproval(pending, result); err != nil {
		a.hub.restoreApproval(pending)
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	writeJSON(response, http.StatusOK, map[string]any{"resolved": true})
}

type promptRequest struct {
	Mode     string        `json:"mode"`
	PlanID   string        `json:"planId"`
	Text     string        `json:"text"`
	ThreadID string        `json:"threadId"`
	Image    *promptImage  `json:"image,omitempty"`
	Images   []promptImage `json:"images,omitempty"`
}

type promptImage struct {
	Data      string `json:"data"`
	path      string
	thumbnail string
}

func (input promptRequest) valid() bool {
	return strings.TrimSpace(input.Text) != "" || input.Image != nil || len(input.Images) > 0
}

func (input promptRequest) attachments() []*promptImage {
	if input.Image != nil {
		return []*promptImage{input.Image}
	}
	images := make([]*promptImage, len(input.Images))
	for i := range input.Images {
		images[i] = &input.Images[i]
	}
	return images
}

func (input promptRequest) localInput() ([]map[string]any, func(), error) {
	items := make([]map[string]any, 0, 2)
	if text := strings.TrimSpace(input.Text); text != "" {
		items = append(items, map[string]any{"type": "text", "text": text})
	}
	if len(input.Images) > maxPromptImages || (input.Image != nil && len(input.Images) > 0) {
		return nil, func() {}, errorsNewPromptImage("invalid image list")
	}
	var paths []string
	cleanup := func() {
		for _, path := range paths {
			_ = os.Remove(path)
		}
	}
	remaining := maxPromptImageBytes
	for _, image := range input.attachments() {
		size, err := image.store(remaining)
		if err != nil {
			cleanup()
			return nil, func() {}, err
		}
		remaining -= size
		paths = append(paths, image.path)
		items = append(items, map[string]any{"type": "localImage", "path": image.path})
	}
	return items, cleanup, nil
}

func (image *promptImage) store(remaining int) (int, error) {
	encoded := strings.TrimSpace(image.Data)
	if encoded == "" || len(encoded) > base64.StdEncoding.EncodedLen(remaining) {
		return 0, errorsNewPromptImage("images are empty or exceed 8 MiB in total")
	}
	data, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || len(data) == 0 || len(data) > remaining {
		return 0, errorsNewPromptImage("image is invalid or too large")
	}
	mimeType := http.DetectContentType(data)
	extension := map[string]string{
		"image/jpeg": ".jpg",
		"image/png":  ".png",
		"image/gif":  ".gif",
		"image/webp": ".webp",
	}[mimeType]
	if extension == "" {
		return 0, errorsNewPromptImage("unsupported image format")
	}
	file, err := os.CreateTemp("", "codex-bridge-prompt-*"+extension)
	if err != nil {
		return 0, fmt.Errorf("store prompt image: %w", err)
	}
	path := file.Name()
	cleanup := func() { _ = os.Remove(path) }
	if _, err := file.Write(data); err != nil {
		_ = file.Close()
		cleanup()
		return 0, fmt.Errorf("store prompt image: %w", err)
	}
	if err := file.Close(); err != nil {
		cleanup()
		return 0, fmt.Errorf("store prompt image: %w", err)
	}
	image.path = filepath.Clean(path)
	image.thumbnail = imageThumbnail(data)
	return len(data), nil
}

// Uploads and completed image views share the same bounded JPEG format.
func imageThumbnail(data []byte) string {
	cfg, _, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 24_000_000/cfg.Height {
		return ""
	}
	src, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return ""
	}
	edge := max(cfg.Width, cfg.Height, 192)
	dst := image.NewRGBA(image.Rect(0, 0, max(1, cfg.Width*192/edge), max(1, cfg.Height*192/edge)))
	draw.Draw(dst, dst.Bounds(), image.White, image.Point{}, draw.Src)
	draw.ApproxBiLinear.Scale(dst, dst.Bounds(), src, src.Bounds(), draw.Over, nil)
	var buf bytes.Buffer
	if jpeg.Encode(&buf, dst, &jpeg.Options{Quality: 82}) != nil {
		return ""
	}
	return base64.StdEncoding.EncodeToString(buf.Bytes())
}

type promptImageError string

func (e promptImageError) Error() string { return string(e) }

func errorsNewPromptImage(message string) error { return promptImageError(message) }

func (a *apiServer) handlePrompt(response http.ResponseWriter, request *http.Request, body []byte) {
	var input promptRequest
	if err := json.Unmarshal(body, &input); err != nil || !input.valid() {
		writeError(response, http.StatusBadRequest, "text or an image is required")
		return
	}
	if input.Mode != "" || input.PlanID != "" {
		writeError(response, http.StatusConflict, "collaboration modes require a shared session")
		return
	}
	items, cleanup, err := input.localInput()
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	defer cleanup()
	threadID, turnID, inProgress := a.hub.activeTurn()
	if input.ThreadID != "" {
		threadID = input.ThreadID
	}
	ctx, cancel := context.WithTimeout(request.Context(), 35*time.Second)
	defer cancel()

	if threadID == "" {
		result, err := a.proxy.call(ctx, "thread/start", map[string]any{"cwd": a.cfg.ProjectDirectory})
		if err != nil {
			writeError(response, http.StatusServiceUnavailable, err.Error())
			return
		}
		var started struct {
			Thread struct {
				ID string `json:"id"`
			} `json:"thread"`
		}
		if json.Unmarshal(result, &started) != nil || started.Thread.ID == "" {
			writeError(response, http.StatusBadGateway, "Codex returned an invalid thread")
			return
		}
		threadID = started.Thread.ID
	}

	method := "turn/start"
	params := map[string]any{
		"threadId": threadID,
		"input":    items,
	}
	if inProgress && turnID != "" {
		method = "turn/steer"
		params["expectedTurnId"] = turnID
	}
	result, err := a.proxy.call(ctx, method, params)
	if err != nil {
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	writeJSON(response, http.StatusAccepted, map[string]any{"method": method, "threadId": threadID, "result": json.RawMessage(result)})
}

func (a *apiServer) handleInterrupt(response http.ResponseWriter, request *http.Request, _ []byte) {
	threadID, turnID, inProgress := a.hub.activeTurn()
	if !inProgress || threadID == "" || turnID == "" {
		writeError(response, http.StatusConflict, "there is no active turn")
		return
	}
	ctx, cancel := context.WithTimeout(request.Context(), 35*time.Second)
	defer cancel()
	if _, err := a.proxy.call(ctx, "turn/interrupt", map[string]any{"threadId": threadID, "turnId": turnID}); err != nil {
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	writeJSON(response, http.StatusAccepted, map[string]any{"interrupted": true})
}

type endpoint func(http.ResponseWriter, *http.Request, []byte)

func (a *apiServer) requireBearer(next endpoint) http.HandlerFunc {
	return func(response http.ResponseWriter, request *http.Request) {
		if !a.auth.bearerValid(request) {
			writeError(response, http.StatusUnauthorized, "unauthorized")
			return
		}
		next(response, request, nil)
	}
}

func (a *apiServer) requireSigned(next endpoint) http.HandlerFunc {
	return func(response http.ResponseWriter, request *http.Request) {
		body, err := io.ReadAll(http.MaxBytesReader(response, request.Body, maxSignedRequestBody))
		if err != nil {
			writeError(response, http.StatusRequestEntityTooLarge, "request body is too large")
			return
		}
		if err := a.auth.verifySigned(request, body); err != nil {
			writeError(response, http.StatusUnauthorized, err.Error())
			return
		}
		next(response, request, body)
	}
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		response.Header().Set("X-Content-Type-Options", "nosniff")
		response.Header().Set("Referrer-Policy", "no-referrer")
		response.Header().Set("Cache-Control", "no-store")
		next.ServeHTTP(response, request)
	})
}

func validDecision(decision string) bool {
	return decision == "accept" || decision == "acceptForSession" || decision == "decline" || decision == "cancel"
}

func writeJSON(response http.ResponseWriter, status int, value any) {
	response.Header().Set("Content-Type", "application/json")
	response.WriteHeader(status)
	if err := json.NewEncoder(response).Encode(value); err != nil {
		log.Printf("encode response: %v", err)
	}
}

func writeError(response http.ResponseWriter, status int, message string) {
	writeJSON(response, status, map[string]any{"error": message})
}
