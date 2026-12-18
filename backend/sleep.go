package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type sleepInhibitionStatus struct {
	PreventSleep       bool   `json:"preventSleep"`
	SilentMode         bool   `json:"silentMode"`
	PhoneNotifications bool   `json:"phoneNotifications"`
	Active             bool   `json:"sleepInhibitionActive"`
	Supported          bool   `json:"sleepInhibitionSupported"`
	Error              string `json:"sleepInhibitionError,omitempty"`
}

type sleepPreferences struct {
	PreventSleep       bool `json:"preventSleep"`
	SilentMode         bool `json:"silentMode"`
	PhoneNotifications bool `json:"phoneNotifications"`
}

type sleepCommandFactory func() (*exec.Cmd, error)
type sleepCommandStopper func(*exec.Cmd) error

type sleepManager struct {
	mu                 sync.Mutex
	settingsPath       string
	enabled            bool
	silentMode         bool
	phoneNotifications bool
	active             bool
	supported          bool
	closing            bool
	lastError          string
	command            *exec.Cmd
	factory            sleepCommandFactory
	stopper            sleepCommandStopper
}

func newSleepManager(settingsPath string) *sleepManager {
	return newSleepManagerWithCommands(
		settingsPath,
		sleepInhibitionSupported(),
		newSleepInhibitionCommand,
		stopSleepInhibitionCommand,
	)
}

func newSleepManagerWithCommands(
	settingsPath string,
	supported bool,
	factory sleepCommandFactory,
	stopper sleepCommandStopper,
) *sleepManager {
	preferences, exists, err := loadSleepPreferences(settingsPath)
	manager := &sleepManager{
		settingsPath:       settingsPath,
		enabled:            preferences.PreventSleep,
		silentMode:         preferences.SilentMode,
		phoneNotifications: preferences.PhoneNotifications,
		supported:          supported,
		factory:            factory,
		stopper:            stopper,
	}
	if err != nil {
		manager.lastError = err.Error()
	} else if !exists {
		if saveErr := savePreferences(settingsPath, preferences); saveErr != nil {
			manager.lastError = saveErr.Error()
		}
	}
	manager.mu.Lock()
	manager.startLocked()
	manager.mu.Unlock()
	return manager
}

func (m *sleepManager) Status() sleepInhibitionStatus {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.enabled && !m.active && !m.closing {
		m.startLocked()
	}
	return m.statusLocked()
}

func (m *sleepManager) SetEnabled(enabled bool) (sleepInhibitionStatus, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := savePreferences(m.settingsPath, sleepPreferences{
		PreventSleep:       enabled,
		SilentMode:         m.silentMode,
		PhoneNotifications: m.phoneNotifications,
	}); err != nil {
		return m.statusLocked(), err
	}
	m.enabled = enabled
	m.lastError = ""
	if enabled {
		m.startLocked()
	} else {
		m.stopLocked()
	}
	return m.statusLocked(), nil
}

func (m *sleepManager) SetSilentMode(enabled bool) (sleepInhibitionStatus, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := savePreferences(m.settingsPath, sleepPreferences{
		PreventSleep:       m.enabled,
		SilentMode:         enabled,
		PhoneNotifications: m.phoneNotifications,
	}); err != nil {
		return m.statusLocked(), err
	}
	m.silentMode = enabled
	return m.statusLocked(), nil
}

func (m *sleepManager) PhoneNotificationsEnabled() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.phoneNotifications
}

func (m *sleepManager) SetPhoneNotifications(enabled bool) (sleepInhibitionStatus, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := savePreferences(m.settingsPath, sleepPreferences{
		PreventSleep:       m.enabled,
		SilentMode:         m.silentMode,
		PhoneNotifications: enabled,
	}); err != nil {
		return m.statusLocked(), err
	}
	m.phoneNotifications = enabled
	return m.statusLocked(), nil
}

func (m *sleepManager) Close() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.closing = true
	m.stopLocked()
}

func (m *sleepManager) startLocked() {
	if !m.enabled || m.active || m.closing {
		return
	}
	if !m.supported {
		m.lastError = "l’inhibition de veille n’est pas prise en charge sur ce système"
		return
	}
	command, err := m.factory()
	if err != nil {
		m.lastError = err.Error()
		return
	}
	if err := command.Start(); err != nil {
		m.lastError = fmt.Sprintf("démarrer l’inhibition de veille : %v", err)
		return
	}
	m.command = command
	m.active = true
	m.lastError = ""
	go m.wait(command)
}

func (m *sleepManager) wait(command *exec.Cmd) {
	err := command.Wait()
	m.mu.Lock()
	if m.command != command {
		m.mu.Unlock()
		return
	}
	m.command = nil
	m.active = false
	restart := m.enabled && !m.closing
	if restart {
		if err == nil {
			m.lastError = "le processus d’inhibition de veille s’est arrêté"
		} else {
			m.lastError = fmt.Sprintf("le processus d’inhibition de veille s’est arrêté : %v", err)
		}
	}
	m.mu.Unlock()
	if restart {
		go m.restartAfterDelay()
	}
}

func (m *sleepManager) restartAfterDelay() {
	time.Sleep(time.Second)
	m.mu.Lock()
	defer m.mu.Unlock()
	m.startLocked()
}

func (m *sleepManager) stopLocked() {
	command := m.command
	m.command = nil
	m.active = false
	if command == nil || command.Process == nil {
		return
	}
	if err := m.stopper(command); err != nil && !errors.Is(err, os.ErrProcessDone) {
		m.lastError = fmt.Sprintf("arrêter l’inhibition de veille : %v", err)
	}
}

func (m *sleepManager) statusLocked() sleepInhibitionStatus {
	return sleepInhibitionStatus{
		PreventSleep:       m.enabled,
		SilentMode:         m.silentMode,
		PhoneNotifications: m.phoneNotifications,
		Active:             m.active,
		Supported:          m.supported,
		Error:              m.lastError,
	}
}

func sleepSettingsPath() string {
	if configured := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONFIG_DIR")); configured != "" {
		return filepath.Join(configured, "settings.json")
	}
	configHome := strings.TrimSpace(os.Getenv("XDG_CONFIG_HOME"))
	if configHome == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return filepath.Join(".config", "codex-bridge", "settings.json")
		}
		configHome = filepath.Join(home, ".config")
	}
	return filepath.Join(configHome, "codex-bridge", "settings.json")
}

func loadSleepPreferences(path string) (preferences sleepPreferences, exists bool, err error) {
	preferences.PreventSleep = true
	preferences.PhoneNotifications = true
	file, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return preferences, false, nil
	}
	if err != nil {
		return preferences, false, fmt.Errorf("lire les préférences du Bridge : %w", err)
	}
	defer file.Close()
	decoder := json.NewDecoder(file)
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&preferences); err != nil {
		return preferences, true, fmt.Errorf("décoder les préférences du Bridge : %w", err)
	}
	return preferences, true, nil
}

func saveSleepPreferences(path string, enabled bool) error {
	preferences, _, err := loadSleepPreferences(path)
	if err != nil {
		return err
	}
	preferences.PreventSleep = enabled
	return savePreferences(path, preferences)
}

func savePreferences(path string, preferences sleepPreferences) error {
	directory := filepath.Dir(path)
	if err := os.MkdirAll(directory, 0o700); err != nil {
		return fmt.Errorf("créer le dossier des réglages de veille : %w", err)
	}
	if err := os.Chmod(directory, 0o700); err != nil {
		return fmt.Errorf("protéger le dossier des réglages de veille : %w", err)
	}
	temporary := fmt.Sprintf("%s.%d.tmp", path, os.Getpid())
	file, err := os.OpenFile(temporary, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("écrire les réglages de veille : %w", err)
	}
	encodeErr := json.NewEncoder(file).Encode(preferences)
	closeErr := file.Close()
	if encodeErr != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("encoder les réglages de veille : %w", encodeErr)
	}
	if closeErr != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("fermer les réglages de veille : %w", closeErr)
	}
	if err := os.Rename(temporary, path); err != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("installer les réglages de veille : %w", err)
	}
	return os.Chmod(path, 0o600)
}
