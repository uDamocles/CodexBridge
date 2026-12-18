package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
)

type config struct {
	Address          string `json:"address"`
	Token            string `json:"token"`
	ProjectID        string `json:"projectId"`
	ProjectName      string `json:"projectName"`
	ProjectDirectory string `json:"projectDirectory"`
	RealCodexBinary  string `json:"realCodexBinary"`
	AllowPublicBind  bool   `json:"allowPublicBind"`
}

func loadConfig() (config, error) {
	cwd, err := os.Getwd()
	if err != nil {
		return config{}, fmt.Errorf("resolve current directory: %w", err)
	}
	return loadConfigFromDirectory(cwd)
}

func loadConfigFromDirectory(directory string) (config, error) {
	return loadConfigFromDirectoryMode(directory, true)
}

func loadDetectedProjectConfig(directory string) (config, error) {
	return loadConfigFromDirectoryMode(directory, false)
}

func loadConfigFromDirectoryMode(directory string, useExplicitConfig bool) (config, error) {
	cwd, err := filepath.Abs(directory)
	if err != nil {
		return config{}, fmt.Errorf("resolve project directory: %w", err)
	}

	cfg := config{
		Address:          "127.0.0.1:8787",
		ProjectID:        filepath.Base(cwd),
		ProjectName:      filepath.Base(cwd),
		ProjectDirectory: cwd,
	}
	configPath := ""
	if useExplicitConfig {
		configPath = strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONFIG"))
	}
	explicitConfig := configPath != ""
	if !explicitConfig {
		configPath = projectConfigPath(cwd)
	}
	if err := loadConfigFile(configPath, &cfg); err != nil {
		if explicitConfig || !errors.Is(err, os.ErrNotExist) {
			return config{}, err
		}
	}

	cfg.Token = envOr("CODEX_BRIDGE_TOKEN", cfg.Token)
	cfg.RealCodexBinary = envOr("CODEX_REAL_BIN", cfg.RealCodexBinary)
	if useExplicitConfig {
		cfg.Address = envOr("CODEX_BRIDGE_ADDR", cfg.Address)
		cfg.ProjectID = envOr("CODEX_BRIDGE_PROJECT_ID", cfg.ProjectID)
		cfg.ProjectName = envOr("CODEX_BRIDGE_PROJECT_NAME", cfg.ProjectName)
		cfg.ProjectDirectory = envOr("CODEX_BRIDGE_CWD", cfg.ProjectDirectory)
	}
	if value := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_ALLOW_PUBLIC_BIND")); value != "" {
		cfg.AllowPublicBind = strings.EqualFold(value, "true")
	}

	if cfg.Token == "" {
		return config{}, errors.New("CODEX_BRIDGE_TOKEN is required")
	}
	if len(cfg.Token) < 32 {
		return config{}, errors.New("CODEX_BRIDGE_TOKEN must contain at least 32 characters")
	}
	if cfg.RealCodexBinary == "" {
		return config{}, errors.New("CODEX_REAL_BIN must point to the real Codex executable")
	}
	if !filepath.IsAbs(cfg.RealCodexBinary) {
		return config{}, errors.New("CODEX_REAL_BIN must be an absolute path")
	}
	if cfg.ProjectID == "" || cfg.ProjectName == "" {
		return config{}, errors.New("project id and name cannot be empty")
	}
	if err := validateAddress(cfg.Address, cfg.AllowPublicBind); err != nil {
		return config{}, err
	}
	return cfg, nil
}

func projectConfigPath(projectDirectory string) string {
	localPath := filepath.Join(projectDirectory, ".codex-bridge.json")
	if _, err := os.Stat(localPath); err == nil || !errors.Is(err, os.ErrNotExist) {
		return localPath
	}

	configDirectory := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_PROJECT_CONFIG_DIR"))
	if configDirectory == "" {
		homeDirectory, err := os.UserHomeDir()
		if err != nil {
			return localPath
		}
		configDirectory = filepath.Join(homeDirectory, ".config", "codex-bridge")
	}
	centralPath := filepath.Join(configDirectory, filepath.Base(projectDirectory)+".json")
	if _, err := os.Stat(centralPath); err == nil || !errors.Is(err, os.ErrNotExist) {
		return centralPath
	}
	return localPath
}

func usesExplicitProjectConfig() bool {
	return strings.EqualFold(strings.TrimSpace(os.Getenv("CODEX_BRIDGE_STATIC_CONFIG")), "true")
}

func loadConfigFile(path string, cfg *config) error {
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	decoder := json.NewDecoder(io.LimitReader(file, 64*1024))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(cfg); err != nil {
		return fmt.Errorf("decode %s: %w", path, err)
	}
	return nil
}

func validateAddress(address string, allowPublic bool) error {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		return fmt.Errorf("invalid CODEX_BRIDGE_ADDR: %w", err)
	}
	ip := net.ParseIP(host)
	if host == "" || (ip != nil && ip.IsUnspecified()) {
		if !allowPublic {
			return errors.New("refusing a wildcard bind; use the WireGuard IP or set CODEX_BRIDGE_ALLOW_PUBLIC_BIND=true explicitly")
		}
	}
	return nil
}

func envOr(name, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(name)); value != "" {
		return value
	}
	return fallback
}
