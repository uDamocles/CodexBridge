package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type brokerClient struct {
	token          string
	controlURL     string
	sessionID      string
	callbackSecret string
	callbackURL    string
	client         *http.Client
	proxy          *proxy
	hub            *hub
	server         *http.Server
	events         chan rpcEnvelope
	mu             sync.RWMutex
	cfg            config
	registered     bool
	closed         chan struct{}
	closeOnce      sync.Once
}

func newBrokerClient(token string, h *hub) (*brokerClient, error) {
	if len(token) < 32 {
		return nil, errors.New("bridge token is missing")
	}
	return &brokerClient{
		token:          token,
		controlURL:     "http://" + envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress),
		sessionID:      randomIdentifier(16),
		callbackSecret: randomIdentifier(32),
		client:         &http.Client{Timeout: 5 * time.Second},
		hub:            h,
		events:         make(chan rpcEnvelope, 512),
		closed:         make(chan struct{}),
	}, nil
}

func (b *brokerClient) start(ctx context.Context, p *proxy) error {
	b.proxy = p
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return fmt.Errorf("start callback listener: %w", err)
	}
	b.callbackURL = "http://" + listener.Addr().String()
	b.server = &http.Server{Handler: b.callbackHandler(), ReadHeaderTimeout: 5 * time.Second}
	go func() {
		if err := b.server.Serve(listener); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Printf("broker callback stopped: %v", err)
		}
	}()
	if err := b.ensureBroker(); err != nil {
		log.Printf("mobile broker unavailable; Codex remains connected: %v", err)
	}
	go b.forwardEvents()
	go b.maintainRegistration()
	go func() {
		<-ctx.Done()
		b.close()
	}()
	return nil
}

func (b *brokerClient) ensureBroker() error {
	if b.brokerHealthy() {
		return nil
	}
	logPath := filepath.Join(os.TempDir(), "codex-mobile-bridge-broker.log")
	logFile, err := os.OpenFile(logPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	command := exec.Command(os.Args[0], "broker")
	command.Env = os.Environ()
	command.Stdin = nil
	command.Stdout = logFile
	command.Stderr = logFile
	detachBroker(command)
	if err := command.Start(); err != nil {
		_ = logFile.Close()
		return fmt.Errorf("start broker: %w", err)
	}
	_ = command.Process.Release()
	_ = logFile.Close()
	for attempt := 0; attempt < 30; attempt++ {
		time.Sleep(100 * time.Millisecond)
		if b.brokerHealthy() {
			return nil
		}
	}
	return errors.New("broker did not become ready")
}

func (b *brokerClient) brokerHealthy() bool {
	request, _ := http.NewRequest(http.MethodGet, b.controlURL+"/internal/healthz", nil)
	request.Header.Set("Authorization", "Bearer "+b.token)
	response, err := b.client.Do(request)
	if err != nil {
		return false
	}
	defer response.Body.Close()
	return response.StatusCode == http.StatusOK
}

func (b *brokerClient) register(cfg config) error {
	snapshot := b.hub.snapshot(0)
	approvals := make([]registeredApproval, 0, len(snapshot.Approvals))
	for _, pending := range snapshot.Approvals {
		approvals = append(approvals, registeredApproval{Value: pending, RPCID: pending.RPCID})
	}
	input := sessionRegistration{
		Model: snapshot.Model, ReasoningEffort: snapshot.ReasoningEffort, TurnStartedAt: snapshot.TurnStartedAt,
		SessionID:        b.sessionID,
		ProjectID:        cfg.ProjectID,
		ProjectName:      cfg.ProjectName,
		ProjectDirectory: cfg.ProjectDirectory,
		CallbackURL:      b.callbackURL,
		CallbackSecret:   b.callbackSecret,
		HasState:         true,
		Connected:        snapshot.Connected,
		ThreadID:         snapshot.ThreadID,
		TurnID:           snapshot.TurnID,
		TurnInProgress:   snapshot.TurnInProgress,
		Approvals:        approvals,
		ProtocolVersion:  3,
	}
	if err := b.post("/internal/v1/sessions", input); err != nil {
		return err
	}
	b.mu.Lock()
	b.cfg = cfg
	b.registered = true
	b.mu.Unlock()
	return nil
}

func (b *brokerClient) observe(envelope rpcEnvelope) {
	select {
	case b.events <- envelope:
	default:
		log.Printf("mobile broker event queue is full; dropping %s", envelope.Method)
	}
}

func (b *brokerClient) forwardEvents() {
	for {
		select {
		case envelope := <-b.events:
			b.mu.RLock()
			registered := b.registered
			b.mu.RUnlock()
			if !registered {
				continue
			}
			if err := b.forwardEvent(envelope); err != nil {
				log.Printf("forward event to mobile broker: %v", err)
			}
		case <-b.closed:
			return
		}
	}
}

func (b *brokerClient) forwardEvent(envelope rpcEnvelope) error {
	path := "/internal/v1/sessions/" + b.sessionID + "/events"
	if err := b.post(path, envelope); err == nil {
		return nil
	}
	b.mu.RLock()
	cfg := b.cfg
	registered := b.registered
	b.mu.RUnlock()
	if !registered {
		return errors.New("conversation is not registered with the broker")
	}
	if err := b.register(cfg); err != nil {
		return fmt.Errorf("re-register conversation: %w", err)
	}
	return b.post(path, envelope)
}

func (b *brokerClient) maintainRegistration() {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			b.mu.RLock()
			cfg := b.cfg
			registered := b.registered
			b.mu.RUnlock()
			if registered {
				if err := b.register(cfg); err != nil {
					log.Printf("refresh mobile broker registration: %v", err)
				}
			}
		case <-b.closed:
			return
		}
	}
}

func (b *brokerClient) close() {
	b.closeOnce.Do(func() {
		b.mu.RLock()
		registered := b.registered
		b.mu.RUnlock()
		if registered {
			_ = b.post("/internal/v1/sessions/"+b.sessionID+"/connection", connectionUpdate{Connected: false})
		}
		close(b.closed)
		if b.server != nil {
			shutdown, cancel := context.WithTimeout(context.Background(), time.Second)
			defer cancel()
			_ = b.server.Shutdown(shutdown)
		}
	})
}

func (b *brokerClient) post(path string, value any) error {
	body, err := json.Marshal(value)
	if err != nil {
		return err
	}
	request, err := http.NewRequest(http.MethodPost, b.controlURL+path, bytes.NewReader(body))
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+b.token)
	request.Header.Set("Content-Type", "application/json")
	response, err := b.client.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		responseBody, _ := io.ReadAll(io.LimitReader(response.Body, 16*1024))
		return fmt.Errorf("broker returned %d: %s", response.StatusCode, strings.TrimSpace(string(responseBody)))
	}
	return nil
}

func (b *brokerClient) callbackHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /commands", b.handleCommand)
	return mux
}

func (b *brokerClient) handleCommand(response http.ResponseWriter, request *http.Request) {
	provided := strings.TrimSpace(strings.TrimPrefix(request.Header.Get("Authorization"), "Bearer "))
	if !secureEqual(provided, b.callbackSecret) {
		writeError(response, http.StatusUnauthorized, "unauthorized")
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(response, request.Body, 256*1024))
	if err != nil {
		writeError(response, http.StatusRequestEntityTooLarge, "command is too large")
		return
	}
	var command proxyCommand
	if json.Unmarshal(body, &command) != nil {
		writeError(response, http.StatusBadRequest, "invalid command")
		return
	}
	result, err := b.executeCommand(request.Context(), command)
	if err != nil {
		writeError(response, http.StatusServiceUnavailable, err.Error())
		return
	}
	if len(result) == 0 {
		result = json.RawMessage(`{"ok":true}`)
	}
	response.Header().Set("Content-Type", "application/json")
	response.WriteHeader(http.StatusOK)
	_, _ = response.Write(result)
}

func (b *brokerClient) executeCommand(ctx context.Context, command proxyCommand) (json.RawMessage, error) {
	switch command.Action {
	case "prompt":
		return b.executePrompt(ctx, command)
	case "interrupt":
		return b.proxy.call(ctx, "turn/interrupt", map[string]any{"threadId": command.ThreadID, "turnId": command.TurnID})
	case "approval":
		line, err := json.Marshal(map[string]any{"id": command.RPCID, "result": command.Result})
		if err != nil {
			return nil, err
		}
		if err := b.proxy.writeLine(line); err != nil {
			return nil, err
		}
		b.hub.recordClientResponse(rpcEnvelope{ID: command.RPCID, Result: command.Result})
		return nil, nil
	case "close":
		b.mu.Lock()
		b.registered = false
		b.mu.Unlock()
		time.AfterFunc(100*time.Millisecond, b.close)
		return json.RawMessage(`{"closed":true}`), nil
	default:
		return nil, errors.New("unsupported command")
	}
}

func (b *brokerClient) executePrompt(ctx context.Context, command proxyCommand) (json.RawMessage, error) {
	if strings.TrimSpace(command.Text) == "" && command.ImagePath == "" && len(command.ImagePaths) == 0 {
		return nil, errors.New("text or an image is required")
	}
	threadID, turnID, inProgress := b.hub.activeTurn()
	if command.ThreadID != "" {
		threadID = command.ThreadID
	}
	if threadID == "" {
		b.mu.RLock()
		directory := b.cfg.ProjectDirectory
		b.mu.RUnlock()
		result, err := b.proxy.call(ctx, "thread/start", map[string]any{"cwd": directory})
		if err != nil {
			return nil, err
		}
		var started struct {
			Thread struct {
				ID string `json:"id"`
			} `json:"thread"`
		}
		if json.Unmarshal(result, &started) != nil || started.Thread.ID == "" {
			return nil, errors.New("Codex returned an invalid thread")
		}
		threadID = started.Thread.ID
	}
	if command.PlanID != "" {
		plan := b.hub.proposedPlan(command.PlanID)
		if plan == "" || command.Mode != "default" || inProgress {
			return nil, errors.New("Ce plan n’est plus disponible.")
		}
		command.Text = strings.TrimSpace(command.Text) + "\n\n" + plan
	}
	method := "turn/start"
	input := make([]map[string]any, 0, 2)
	if text := strings.TrimSpace(command.Text); text != "" {
		input = append(input, map[string]any{"type": "text", "text": text})
	}
	if command.ImagePath != "" {
		input = append(input, map[string]any{"type": "localImage", "path": command.ImagePath})
	}
	for _, path := range command.ImagePaths {
		input = append(input, map[string]any{"type": "localImage", "path": path})
	}
	params := map[string]any{"threadId": threadID, "input": input}
	if command.Mode != "" {
		b.hub.mu.RLock()
		current := b.hub.collaborationMode
		b.hub.mu.RUnlock()
		if command.PlanID == "" && current != command.Mode {
			return nil, errors.New("Le mode a changé. Actualisez la conversation.")
		}
		if !inProgress && (command.Mode == "plan" || command.PlanID != "") {
			mode, err := b.hub.modeSettings(command.Mode)
			if err != nil {
				return nil, err
			}
			params["collaborationMode"] = mode
		}
	}
	if inProgress && turnID != "" {
		method = "turn/steer"
		params["expectedTurnId"] = turnID
	}
	result, err := b.proxy.call(ctx, method, params)
	if err != nil {
		return nil, err
	}
	if command.PlanID != "" {
		turn, _ := decodeObject(result)["turn"].(map[string]any)
		b.hub.mu.Lock()
		if b.hub.planID == command.PlanID {
			b.hub.planID = ""
		}
		b.hub.mu.Unlock()
		b.hub.setCollaborationMode("default", stringValue(turn, "id"))
	}
	return json.Marshal(map[string]any{"method": method, "threadId": threadID, "result": json.RawMessage(result)})
}

func randomIdentifier(bytesCount int) string {
	value := make([]byte, bytesCount)
	if _, err := rand.Read(value); err != nil {
		panic(err)
	}
	return hex.EncodeToString(value)
}
