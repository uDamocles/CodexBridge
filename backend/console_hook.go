package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const consoleHookStatus = "Synchronisation console Codex Bridge"

var consoleHookHTTPClient = &http.Client{Timeout: 2 * time.Second}

type consoleHookEvent struct {
	SessionID            string          `json:"session_id"`
	TranscriptPath       string          `json:"transcript_path"`
	CWD                  string          `json:"cwd"`
	HookEventName        string          `json:"hook_event_name"`
	Model                string          `json:"model"`
	TurnID               string          `json:"turn_id"`
	Prompt               string          `json:"prompt"`
	LastAssistantMessage string          `json:"last_assistant_message"`
	PermissionMode       string          `json:"permission_mode"`
	ToolName             string          `json:"tool_name"`
	ToolInput            json.RawMessage `json:"tool_input"`
	Reason               string          `json:"reason"`
	ConversationTitle    string          `json:"codex_bridge_conversation_title,omitempty"`
}

func runConsoleHookCommand(args []string, input io.Reader, output io.Writer) error {
	configDirectory := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONFIG_DIR"))
	if configDirectory == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return fmt.Errorf("resolve configuration directory: %w", err)
		}
		configDirectory = filepath.Join(home, ".config", "codex-bridge")
	}
	tokenFile := filepath.Join(configDirectory, "bridge.token")
	controlAddress := envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)
	for len(args) > 0 {
		switch args[0] {
		case "--token-file":
			if len(args) < 2 || strings.TrimSpace(args[1]) == "" {
				return errors.New("--token-file requires a path")
			}
			tokenFile = args[1]
			args = args[2:]
		case "--control-address":
			if len(args) < 2 || strings.TrimSpace(args[1]) == "" {
				return errors.New("--control-address requires an address")
			}
			controlAddress = args[1]
			args = args[2:]
		default:
			return fmt.Errorf("unknown console hook option: %s", args[0])
		}
	}

	var event consoleHookEvent
	if err := json.NewDecoder(io.LimitReader(input, 2*1024*1024)).Decode(&event); err != nil {
		return fmt.Errorf("decode Codex hook event: %w", err)
	}
	defer writeConsoleHookNoop(event.HookEventName, output)
	if strings.EqualFold(strings.TrimSpace(os.Getenv("CODEX_BRIDGE_PROXY_ACTIVE")), "true") ||
		strings.TrimSpace(os.Getenv("CODEX_BRIDGE_PROXY_ACTIVE")) == "1" {
		return nil
	}
	if title := codexConsoleThreadName(event.SessionID); title != "" {
		event.ConversationTitle = title
	}
	if err := validateHookControlAddress(controlAddress); err != nil {
		return err
	}
	token, err := os.ReadFile(tokenFile)
	if err != nil {
		return nil
	}
	cleanToken := strings.TrimSpace(string(token))
	if len(cleanToken) < 32 {
		return nil
	}
	body, err := json.Marshal(event)
	if err != nil {
		return err
	}
	request, err := http.NewRequest(
		http.MethodPost,
		"http://"+controlAddress+"/internal/v1/hooks",
		bytes.NewReader(body),
	)
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+cleanToken)
	request.Header.Set("Content-Type", "application/json")
	response, err := consoleHookHTTPClient.Do(request)
	if err != nil {
		return nil
	}
	defer response.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 16*1024))
	return nil
}

func validateHookControlAddress(address string) error {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		return fmt.Errorf("invalid console hook control address: %w", err)
	}
	ip := net.ParseIP(host)
	if host != "localhost" && (ip == nil || !ip.IsLoopback()) {
		return errors.New("console hooks only send credentials to a loopback address")
	}
	return nil
}

func writeConsoleHookNoop(eventName string, output io.Writer) {
	if eventName == "Stop" {
		_, _ = io.WriteString(output, "{}\n")
	}
}

func (b *brokerServer) handleConsoleHook(response http.ResponseWriter, _ *http.Request, body []byte) {
	var event consoleHookEvent
	if json.Unmarshal(body, &event) != nil || strings.TrimSpace(event.SessionID) == "" || strings.TrimSpace(event.CWD) == "" {
		writeError(response, http.StatusBadRequest, "invalid Codex hook event")
		return
	}
	// The peer connection already carries complete events and pending requests.
	// Do not downgrade it or duplicate messages and lifecycle notifications.
	b.registry.mu.RLock()
	existing := b.registry.sessions[event.SessionID]
	controlled := existing != nil && existing.console != nil
	b.registry.mu.RUnlock()
	if controlled {
		if event.HookEventName == "UserPromptSubmit" && strings.TrimSpace(event.Prompt) != "" {
			b.registry.recordUserPrompt(event.SessionID, time.Now().UTC())
		}
		if event.ConversationTitle != "" {
			b.registry.setAutomaticSessionName(event.SessionID, event.ConversationTitle)
		}
		writeJSON(response, http.StatusOK, map[string]any{"recorded": true})
		return
	}
	cfg, err := consoleProjectConfig(event.CWD)
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	threadID := event.SessionID
	turnID := event.TurnID
	connected := event.HookEventName != "SessionEnd"
	turnInProgress := false
	if existing, ok := b.registry.session(event.SessionID); ok {
		threadID, _, turnInProgress = existing.hub.activeTurn()
		if threadID == "" {
			threadID = event.SessionID
		}
	}
	switch event.HookEventName {
	case "UserPromptSubmit":
		turnInProgress = true
	case "Stop", "Interrupt", "SessionEnd":
		turnInProgress = false
	}
	session, err := b.registry.register(sessionRegistration{
		SessionID:        event.SessionID,
		ProjectID:        cfg.ProjectID,
		ProjectName:      cfg.ProjectName,
		ProjectDirectory: cfg.ProjectDirectory,
		Source:           "console",
		HasState:         true,
		Connected:        connected,
		ThreadID:         threadID,
		TurnID:           turnID,
		TurnInProgress:   turnInProgress,
		ProtocolVersion:  3,
	})
	if err != nil {
		writeError(response, http.StatusBadRequest, err.Error())
		return
	}
	title := event.ConversationTitle
	if title == "" && event.HookEventName == "UserPromptSubmit" {
		title = consoleConversationTitle(event.Prompt)
	}
	if title != "" {
		b.registry.setAutomaticSessionName(event.SessionID, title)
	}
	recordConsoleHookEvent(session, event)
	writeJSON(response, http.StatusOK, map[string]any{"recorded": true})
}

func consoleConversationTitle(prompt string) string {
	title := strings.Join(strings.Fields(prompt), " ")
	const maxTitleRunes = 80
	runes := []rune(title)
	if len(runes) <= maxTitleRunes {
		return title
	}
	return strings.TrimSpace(string(runes[:maxTitleRunes-1])) + "…"
}

func codexConsoleThreadName(sessionID string) string {
	if strings.TrimSpace(sessionID) == "" {
		return ""
	}
	codexHome := codexHomeDir()
	if codexHome == "" {
		return ""
	}
	file, err := os.Open(filepath.Join(codexHome, "session_index.jsonl"))
	if err != nil {
		return ""
	}
	defer file.Close()
	var title string
	scanner := bufio.NewScanner(file)
	scanner.Buffer(make([]byte, 64*1024), 1024*1024)
	for scanner.Scan() {
		var entry struct {
			ID         string `json:"id"`
			ThreadName string `json:"thread_name"`
		}
		if json.Unmarshal(scanner.Bytes(), &entry) == nil && entry.ID == sessionID {
			title = entry.ThreadName
		}
	}
	return consoleConversationTitle(title)
}

func consoleProjectConfig(directory string) (config, error) {
	absolute, err := filepath.Abs(directory)
	if err != nil {
		return config{}, fmt.Errorf("resolve console project directory: %w", err)
	}
	cfg := config{
		ProjectID:        filepath.Base(absolute),
		ProjectName:      filepath.Base(absolute),
		ProjectDirectory: absolute,
	}
	if err := loadConfigFile(projectConfigPath(absolute), &cfg); err != nil && !errors.Is(err, os.ErrNotExist) {
		return config{}, err
	}
	if strings.TrimSpace(cfg.ProjectID) == "" {
		cfg.ProjectID = filepath.Base(absolute)
	}
	if strings.TrimSpace(cfg.ProjectName) == "" {
		cfg.ProjectName = cfg.ProjectID
	}
	if strings.TrimSpace(cfg.ProjectDirectory) == "" {
		cfg.ProjectDirectory = absolute
	}
	return cfg, nil
}

func recordConsoleHookEvent(session *brokerSession, event consoleHookEvent) {
	// Hooks also carry the effective model on older, hook-only consoles.
	// Preserve daemon-provided effort when the model itself is unchanged.
	session.hub.mu.RLock()
	knownModel := session.hub.model
	session.hub.mu.RUnlock()
	if event.Model != "" && knownModel != event.Model {
		session.hub.setModel(event.Model, "")
	}
	threadID := event.SessionID
	turnID := event.TurnID
	itemSuffix := turnID
	if itemSuffix == "" {
		itemSuffix = fmt.Sprintf("%d", time.Now().UnixNano())
	}
	switch event.HookEventName {
	case "PermissionRequest":
		// Pre-review event: no confirmed human approval prompt yet.
	case "SessionStart":
		session.hub.publish(bridgeEvent{
			Kind:     "activity",
			Method:   "console/sessionStarted",
			ThreadID: threadID,
			Text:     "Conversation lancée depuis la console",
		})
	case "UserPromptSubmit":
		session.hub.recordServerMessage(rpcEnvelope{
			Method: "turn/started",
			Params: mustJSON(map[string]any{
				"threadId": threadID,
				"turn":     map[string]any{"id": turnID, "status": "inProgress"},
			}),
		})
		session.hub.recordServerMessage(rpcEnvelope{
			Method: "item/completed",
			Params: mustJSON(map[string]any{
				"threadId": threadID,
				"turnId":   turnID,
				"item": map[string]any{
					"id":      fmt.Sprintf("console-user-%s-%d", itemSuffix, time.Now().UnixNano()),
					"type":    "userMessage",
					"status":  "completed",
					"content": event.Prompt,
				},
			}),
		})
	case "Stop":
		if message := strings.TrimSpace(event.LastAssistantMessage); message != "" {
			session.hub.recordServerMessage(rpcEnvelope{
				Method: "item/completed",
				Params: mustJSON(map[string]any{
					"threadId": threadID,
					"turnId":   turnID,
					"item": map[string]any{
						"id":     "console-agent-" + itemSuffix,
						"type":   "agentMessage",
						"status": "completed",
						"text":   message,
					},
				}),
			})
		}
		session.hub.recordServerMessage(rpcEnvelope{
			Method: "turn/completed",
			Params: mustJSON(map[string]any{
				"threadId": threadID,
				"turn":     map[string]any{"id": turnID, "status": "completed"},
			}),
		})
	case "Interrupt":
		session.hub.recordServerMessage(rpcEnvelope{
			Method: "turn/completed",
			Params: mustJSON(map[string]any{
				"threadId": threadID,
				"turn":     map[string]any{"id": turnID, "status": "interrupted"},
			}),
		})
	}
}

func upsertConsoleHooks(path, hookBinary, tokenFile, controlAddress string) error {
	root := map[string]json.RawMessage{}
	contents, err := os.ReadFile(path)
	if err == nil {
		if err := json.Unmarshal(contents, &root); err != nil {
			return fmt.Errorf("decode global Codex hooks: %w", err)
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("read global Codex hooks: %w", err)
	}
	hooks := map[string]json.RawMessage{}
	if raw, exists := root["hooks"]; exists {
		if err := json.Unmarshal(raw, &hooks); err != nil {
			return fmt.Errorf("decode global Codex hook events: %w", err)
		}
	}
	command := hookExecutable(hookBinary) + " hook console --token-file " + shellQuote(tokenFile) +
		" --control-address " + shellQuote(controlAddress)
	for _, eventName := range []string{"SessionStart", "UserPromptSubmit", "Stop", "Interrupt", "SessionEnd", "PermissionRequest"} {
		groups := []json.RawMessage{}
		if raw, exists := hooks[eventName]; exists {
			if err := json.Unmarshal(raw, &groups); err != nil {
				return fmt.Errorf("decode global %s hooks: %w", eventName, err)
			}
		}
		filtered := make([]json.RawMessage, 0, len(groups)+1)
		for _, group := range groups {
			updated, keep, err := removeConsoleHookHandlers(group)
			if err != nil {
				return err
			}
			if keep {
				filtered = append(filtered, updated)
			}
		}
		group := map[string]any{
			"hooks": []map[string]any{{
				"type":          "command",
				"command":       command,
				"timeout":       3,
				"statusMessage": consoleHookStatus,
				"async":         eventName != "SessionEnd" && eventName != "PermissionRequest",
			}},
		}
		if eventName == "SessionStart" {
			group["matcher"] = "^(startup|resume|clear)$"
		}
		encoded, err := json.Marshal(group)
		if err != nil {
			return err
		}
		filtered = append(filtered, encoded)
		hooks[eventName], err = json.Marshal(filtered)
		if err != nil {
			return err
		}
	}
	root["hooks"], err = json.Marshal(hooks)
	if err != nil {
		return err
	}
	root["description"] = json.RawMessage(`"Global Codex hooks managed in part by Codex Bridge."`)
	updated, err := json.MarshalIndent(root, "", "  ")
	if err != nil {
		return err
	}
	return writePrivateFile(path, append(updated, '\n'))
}

func removeConsoleHookHandlers(raw json.RawMessage) (json.RawMessage, bool, error) {
	group := map[string]json.RawMessage{}
	if err := json.Unmarshal(raw, &group); err != nil {
		return nil, false, fmt.Errorf("decode existing console hook: %w", err)
	}
	var handlers []json.RawMessage
	if rawHandlers, exists := group["hooks"]; exists {
		if err := json.Unmarshal(rawHandlers, &handlers); err != nil {
			return nil, false, fmt.Errorf("decode existing console hook handlers: %w", err)
		}
	}
	filtered := make([]json.RawMessage, 0, len(handlers))
	for _, rawHandler := range handlers {
		var handler struct {
			Command       string `json:"command"`
			StatusMessage string `json:"statusMessage"`
		}
		if err := json.Unmarshal(rawHandler, &handler); err != nil {
			return nil, false, fmt.Errorf("decode existing console hook handler: %w", err)
		}
		if handler.StatusMessage == consoleHookStatus || strings.Contains(handler.Command, " hook console ") {
			continue
		}
		filtered = append(filtered, rawHandler)
	}
	if len(filtered) == 0 {
		return nil, false, nil
	}
	group["hooks"], _ = json.Marshal(filtered)
	updated, err := json.Marshal(group)
	return updated, true, err
}
