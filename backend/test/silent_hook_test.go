package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSilentHookRechecksSettingsForEverySound(t *testing.T) {
	settingsPath := filepath.Join(t.TempDir(), "settings.json")
	event := `{"tool_name":"Bash","tool_input":{"command":"/usr/bin/afplay /System/Library/Sounds/Glass.aiff"}}`

	if err := savePreferences(settingsPath, sleepPreferences{PreventSleep: true}); err != nil {
		t.Fatal(err)
	}
	var output bytes.Buffer
	if err := runSilentHookCommand(
		[]string{"--settings", settingsPath},
		strings.NewReader(event),
		&output,
	); err != nil {
		t.Fatal(err)
	}
	if output.Len() != 0 {
		t.Fatalf("sound was changed while silent mode was disabled: %s", output.String())
	}

	if err := savePreferences(settingsPath, sleepPreferences{PreventSleep: true, SilentMode: true}); err != nil {
		t.Fatal(err)
	}
	if err := runSilentHookCommand(
		[]string{"--settings", settingsPath},
		strings.NewReader(event),
		&output,
	); err != nil {
		t.Fatal(err)
	}
	var response struct {
		HookSpecificOutput struct {
			PermissionDecision string `json:"permissionDecision"`
			UpdatedInput       struct {
				Command string `json:"command"`
			} `json:"updatedInput"`
		} `json:"hookSpecificOutput"`
	}
	if err := json.Unmarshal(output.Bytes(), &response); err != nil {
		t.Fatal(err)
	}
	if response.HookSpecificOutput.PermissionDecision != "allow" ||
		response.HookSpecificOutput.UpdatedInput.Command != ":" {
		t.Fatalf("unexpected hook response: %s", output.String())
	}
}

func TestSilentHookIgnoresCommandsThatOnlyMentionSoundPlayers(t *testing.T) {
	settingsPath := filepath.Join(t.TempDir(), "settings.json")
	if err := savePreferences(settingsPath, sleepPreferences{PreventSleep: true, SilentMode: true}); err != nil {
		t.Fatal(err)
	}
	event := `{"tool_name":"Bash","tool_input":{"command":"rg -n afplay AGENTS.md"}}`
	var output bytes.Buffer
	if err := runSilentHookCommand(
		[]string{"--settings", settingsPath},
		strings.NewReader(event),
		&output,
	); err != nil {
		t.Fatal(err)
	}
	if output.Len() != 0 {
		t.Fatalf("non-sound command was changed: %s", output.String())
	}
}

func TestInstallCodexSilentIntegrationPreservesAndUpdatesGlobalConfig(t *testing.T) {
	codexHome := t.TempDir()
	agentsPath := filepath.Join(codexHome, "AGENTS.md")
	if err := os.WriteFile(agentsPath, []byte("# Existing instructions\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	hooksPath := filepath.Join(codexHome, "hooks.json")
	existingHooks := `{"custom":true,"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"keep-me","statusMessage":"Keep me"},{"type":"command","command":"old hook silent --settings old","statusMessage":"Application du mode silencieux Codex Bridge"}]}],"PostToolUse":[{"matcher":"Bash","hooks":[]}]}}`
	if err := os.WriteFile(hooksPath, []byte(existingHooks), 0o600); err != nil {
		t.Fatal(err)
	}
	settingsPath := filepath.Join(t.TempDir(), "settings.json")
	for range 2 {
		if err := installCodexSilentIntegration(
			codexHome,
			"/opt/codex bridge/codex-mobile-bridge",
			settingsPath,
		); err != nil {
			t.Fatal(err)
		}
	}

	agents, err := os.ReadFile(agentsPath)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(agents), "# Existing instructions") ||
		strings.Count(string(agents), silentModeBlockStart) != 1 ||
		!strings.Contains(string(agents), settingsPath) {
		t.Fatalf("unexpected global instructions:\n%s", agents)
	}
	var hooks map[string]any
	contents, err := os.ReadFile(hooksPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(contents, &hooks); err != nil {
		t.Fatal(err)
	}
	if hooks["custom"] != true || strings.Count(string(contents), silentHookStatus) != 1 ||
		!strings.Contains(string(contents), "hook silent --settings") ||
		!strings.Contains(string(contents), "keep-me") ||
		strings.Count(string(contents), consoleHookStatus) != 6 ||
		!strings.Contains(string(contents), "hook console --token-file") {
		t.Fatalf("unexpected global hooks:\n%s", contents)
	}
}
