package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLoadConfigReadsProjectFileAndEnvironmentSecrets(t *testing.T) {
	t.Setenv("CODEX_BRIDGE_CONFIG", "")
	t.Setenv("CODEX_BRIDGE_CWD", "")
	t.Setenv("CODEX_BRIDGE_ADDR", "")
	t.Setenv("CODEX_BRIDGE_PROJECT_ID", "")
	t.Setenv("CODEX_BRIDGE_PROJECT_NAME", "")
	directory := t.TempDir()
	previousDirectory, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Chdir(directory); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(previousDirectory) })
	loadedDirectory, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_BRIDGE_TOKEN", strings.Repeat("s", 32))
	t.Setenv("CODEX_REAL_BIN", "/usr/local/bin/codex-real")

	contents := []byte(`{"address":"10.14.0.1:8791","projectId":"mobile","projectName":"Mobile app"}`)
	if err := os.WriteFile(filepath.Join(directory, ".codex-bridge.json"), contents, 0o600); err != nil {
		t.Fatal(err)
	}

	cfg, err := loadConfig()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.Address != "10.14.0.1:8791" || cfg.ProjectID != "mobile" || cfg.ProjectName != "Mobile app" {
		t.Fatalf("unexpected config: %#v", cfg)
	}
	if cfg.Token != strings.Repeat("s", 32) || cfg.ProjectDirectory != loadedDirectory {
		t.Fatalf("environment/defaults were not merged: %#v", cfg)
	}
}

func TestLoadConfigRejectsUnknownProjectSetting(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bridge.json")
	if err := os.WriteFile(path, []byte(`{"unknown":true}`), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_BRIDGE_CONFIG", path)
	t.Setenv("CODEX_BRIDGE_TOKEN", strings.Repeat("s", 32))
	t.Setenv("CODEX_REAL_BIN", "/usr/local/bin/codex-real")

	if _, err := loadConfig(); err == nil || !strings.Contains(err.Error(), "unknown field") {
		t.Fatalf("expected unknown field error, got %v", err)
	}
}

func TestLoadConfigUsesCentralProjectConfigAsFallback(t *testing.T) {
	projectDirectory := filepath.Join(t.TempDir(), "cake_pbx")
	if err := os.Mkdir(projectDirectory, 0o700); err != nil {
		t.Fatal(err)
	}
	configDirectory := t.TempDir()
	t.Setenv("CODEX_BRIDGE_CONFIG", "")
	t.Setenv("CODEX_BRIDGE_PROJECT_CONFIG_DIR", configDirectory)
	t.Setenv("CODEX_BRIDGE_TOKEN", strings.Repeat("s", 32))
	t.Setenv("CODEX_REAL_BIN", "/usr/local/bin/codex-real")
	contents := []byte(`{"address":"10.14.0.1:8788","projectId":"cake_pbx","projectName":"Cake PBX"}`)
	if err := os.WriteFile(filepath.Join(configDirectory, "cake_pbx.json"), contents, 0o600); err != nil {
		t.Fatal(err)
	}

	cfg, err := loadConfigFromDirectory(projectDirectory)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Address != "10.14.0.1:8788" || cfg.ProjectName != "Cake PBX" {
		t.Fatalf("unexpected central project config: %#v", cfg)
	}
}

func TestDetectedProjectIgnoresForcedProjectConfig(t *testing.T) {
	projectDirectory := filepath.Join(t.TempDir(), "detected-project")
	if err := os.Mkdir(projectDirectory, 0o700); err != nil {
		t.Fatal(err)
	}
	local := []byte(`{"address":"10.14.0.1:8793","projectId":"detected","projectName":"Detected"}`)
	if err := os.WriteFile(filepath.Join(projectDirectory, ".codex-bridge.json"), local, 0o600); err != nil {
		t.Fatal(err)
	}
	forcedPath := filepath.Join(t.TempDir(), "forced.json")
	forced := []byte(`{"address":"10.14.0.1:8788","projectId":"forced","projectName":"Forced"}`)
	if err := os.WriteFile(forcedPath, forced, 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_BRIDGE_CONFIG", forcedPath)
	t.Setenv("CODEX_BRIDGE_PROJECT_NAME", "Still forced")
	t.Setenv("CODEX_BRIDGE_TOKEN", strings.Repeat("s", 32))
	t.Setenv("CODEX_REAL_BIN", "/usr/local/bin/codex-real")

	cfg, err := loadDetectedProjectConfig(projectDirectory)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.ProjectID != "detected" || cfg.ProjectName != "Detected" || cfg.Address != "10.14.0.1:8793" {
		t.Fatalf("forced config leaked into detected project: %#v", cfg)
	}
}
