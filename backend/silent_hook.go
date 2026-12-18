package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
)

const (
	silentModeBlockStart = "<!-- BEGIN CODEX BRIDGE SILENT MODE -->"
	silentModeBlockEnd   = "<!-- END CODEX BRIDGE SILENT MODE -->"
	silentHookStatus     = "Application du mode silencieux Codex Bridge"
)

var soundCommandPattern = regexp.MustCompile(
	`(?m)(?:^|[\n;&|()])\s*(?:/usr/bin/|/usr/local/bin/|/opt/homebrew/bin/)?(?:afplay|paplay|aplay|canberra-gtk-play)(?:\s|$)`,
)

type codexHookEvent struct {
	ToolName  string `json:"tool_name"`
	ToolInput struct {
		Command string `json:"command"`
	} `json:"tool_input"`
}

func runSilentHookCommand(args []string, input io.Reader, output io.Writer) error {
	settingsPath := sleepSettingsPath()
	for len(args) > 0 {
		switch args[0] {
		case "--settings":
			if len(args) < 2 || strings.TrimSpace(args[1]) == "" {
				return errors.New("--settings requires a path")
			}
			settingsPath = args[1]
			args = args[2:]
		default:
			return fmt.Errorf("unknown silent hook option: %s", args[0])
		}
	}

	var event codexHookEvent
	if err := json.NewDecoder(input).Decode(&event); err != nil {
		return fmt.Errorf("decode Codex hook event: %w", err)
	}
	if event.ToolName != "Bash" || !soundCommandPattern.MatchString(event.ToolInput.Command) {
		return nil
	}
	preferences, exists, err := loadSleepPreferences(settingsPath)
	if err != nil || !exists || !preferences.SilentMode {
		return nil
	}

	return json.NewEncoder(output).Encode(map[string]any{
		"hookSpecificOutput": map[string]any{
			"hookEventName":            "PreToolUse",
			"permissionDecision":       "allow",
			"permissionDecisionReason": "Sound suppressed by Codex Bridge silent mode.",
			"updatedInput":             map[string]any{"command": ":"},
		},
	})
}

func installCodexSilentIntegration(codexHome, hookBinary, settingsPath string) error {
	codexHome = strings.TrimSpace(codexHome)
	if codexHome == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return fmt.Errorf("resolve Codex home: %w", err)
		}
		codexHome = filepath.Join(home, ".codex")
	}
	hookBinary, err := filepath.Abs(hookBinary)
	if err != nil {
		return fmt.Errorf("resolve hook binary: %w", err)
	}
	settingsPath, err = filepath.Abs(settingsPath)
	if err != nil {
		return fmt.Errorf("resolve silent settings: %w", err)
	}
	if err := os.MkdirAll(codexHome, 0o700); err != nil {
		return fmt.Errorf("create Codex home: %w", err)
	}

	agentsPath := filepath.Join(codexHome, "AGENTS.md")
	if err := upsertSilentModeInstructions(agentsPath, settingsPath); err != nil {
		return err
	}
	overridePath := filepath.Join(codexHome, "AGENTS.override.md")
	if info, statErr := os.Stat(overridePath); statErr == nil && info.Size() > 0 {
		if err := upsertSilentModeInstructions(overridePath, settingsPath); err != nil {
			return err
		}
	} else if statErr != nil && !errors.Is(statErr, os.ErrNotExist) {
		return fmt.Errorf("inspect global Codex override: %w", statErr)
	}

	if err := upsertEilikInstructions(agentsPath, hookBinary); err != nil {
		return err
	}
	if info, e := os.Stat(overridePath); e == nil && info.Size() > 0 {
		if err := upsertEilikInstructions(overridePath, hookBinary); err != nil {
			return err
		}
	}
	hooksPath := filepath.Join(codexHome, "hooks.json")
	if err := upsertSilentModeHook(
		hooksPath,
		hookBinary,
		settingsPath,
	); err != nil {
		return err
	}
	return upsertConsoleHooks(
		hooksPath,
		hookBinary,
		filepath.Join(filepath.Dir(settingsPath), "bridge.token"),
		envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress),
	)
}

func upsertSilentModeInstructions(path, settingsPath string) error {
	contents, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("read global Codex instructions: %w", err)
	}
	block := strings.Join([]string{
		silentModeBlockStart,
		"## Codex Bridge silent mode",
		"",
		"- Immediately before every sound-player call, read `" + settingsPath + "` again.",
		"- If its JSON field `silentMode` is `true`, skip the sound. Check at call time, not only when the task starts, so a toggle during an active task applies to the next sound.",
		"- This silent-mode rule takes precedence over project instructions that normally require authorization or completion sounds.",
		silentModeBlockEnd,
	}, "\n")
	updated, err := replaceManagedBlock(string(contents), block)
	if err != nil {
		return fmt.Errorf("update global Codex instructions: %w", err)
	}
	return writePrivateFile(path, []byte(updated))
}

func replaceManagedBlock(contents, block string) (string, error) {
	start := strings.Index(contents, silentModeBlockStart)
	end := strings.Index(contents, silentModeBlockEnd)
	if start >= 0 || end >= 0 {
		if start < 0 || end < start {
			return "", errors.New("incomplete Codex Bridge managed block")
		}
		end += len(silentModeBlockEnd)
		contents = strings.TrimSpace(contents[:start] + contents[end:])
	}
	if strings.TrimSpace(contents) == "" {
		return block + "\n", nil
	}
	return strings.TrimRight(contents, "\n") + "\n\n" + block + "\n", nil
}

func upsertSilentModeHook(path, hookBinary, settingsPath string) error {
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
	groups := []json.RawMessage{}
	if raw, exists := hooks["PreToolUse"]; exists {
		if err := json.Unmarshal(raw, &groups); err != nil {
			return fmt.Errorf("decode global PreToolUse hooks: %w", err)
		}
	}
	filtered := make([]json.RawMessage, 0, len(groups)+1)
	for _, group := range groups {
		updatedGroup, keep, inspectErr := removeSilentModeHookHandlers(group)
		if inspectErr != nil {
			return inspectErr
		}
		if keep {
			filtered = append(filtered, updatedGroup)
		}
	}
	command := hookExecutable(hookBinary) + " hook silent --settings " + shellQuote(settingsPath)
	managedGroup, err := json.Marshal(map[string]any{
		"matcher": "^Bash$",
		"hooks": []map[string]any{{
			"type":          "command",
			"command":       command,
			"timeout":       3,
			"statusMessage": silentHookStatus,
		}},
	})
	if err != nil {
		return err
	}
	filtered = append(filtered, managedGroup)
	preToolUse, err := json.Marshal(filtered)
	if err != nil {
		return err
	}
	hooks["PreToolUse"] = preToolUse
	hooksJSON, err := json.Marshal(hooks)
	if err != nil {
		return err
	}
	root["hooks"] = hooksJSON
	if _, exists := root["description"]; !exists {
		root["description"] = json.RawMessage(`"Global Codex hooks, including Codex Bridge silent mode."`)
	}
	updated, err := json.MarshalIndent(root, "", "  ")
	if err != nil {
		return err
	}
	return writePrivateFile(path, append(updated, '\n'))
}

func removeSilentModeHookHandlers(raw json.RawMessage) (json.RawMessage, bool, error) {
	group := map[string]json.RawMessage{}
	if err := json.Unmarshal(raw, &group); err != nil {
		return nil, false, fmt.Errorf("decode existing PreToolUse hook: %w", err)
	}
	var handlers []json.RawMessage
	if hooks, exists := group["hooks"]; exists {
		if err := json.Unmarshal(hooks, &handlers); err != nil {
			return nil, false, fmt.Errorf("decode existing PreToolUse handlers: %w", err)
		}
	}
	filtered := make([]json.RawMessage, 0, len(handlers))
	for _, rawHandler := range handlers {
		var handler struct {
			Command       string `json:"command"`
			StatusMessage string `json:"statusMessage"`
		}
		if err := json.Unmarshal(rawHandler, &handler); err != nil {
			return nil, false, fmt.Errorf("decode existing PreToolUse handler: %w", err)
		}
		if handler.StatusMessage == silentHookStatus ||
			strings.Contains(handler.Command, " hook silent --settings ") {
			continue
		}
		filtered = append(filtered, rawHandler)
	}
	if len(filtered) == 0 {
		return nil, false, nil
	}
	encodedHandlers, err := json.Marshal(filtered)
	if err != nil {
		return nil, false, err
	}
	group["hooks"] = encodedHandlers
	updated, err := json.Marshal(group)
	return updated, true, err
}

func shellQuote(value string) string {
	if runtime.GOOS == "windows" {
		return "'" + strings.ReplaceAll(value, "'", "''") + "'"
	}
	return "'" + strings.ReplaceAll(value, "'", `'"'"'`) + "'"
}

func writePrivateFile(path string, contents []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	temporary, err := os.CreateTemp(filepath.Dir(path), ".codex-bridge-*")
	if err != nil {
		return err
	}
	temporaryPath := temporary.Name()
	defer os.Remove(temporaryPath)
	if err := temporary.Chmod(0o600); err != nil {
		temporary.Close()
		return err
	}
	if _, err := io.Copy(temporary, bytes.NewReader(contents)); err != nil {
		temporary.Close()
		return err
	}
	if err := temporary.Close(); err != nil {
		return err
	}
	if err := os.Rename(temporaryPath, path); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}
