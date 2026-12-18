package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

type conversationNameStore struct {
	mu    sync.Mutex
	path  string
	names map[string]string
}

func newConversationNameStore(path string) *conversationNameStore {
	store := &conversationNameStore{path: path, names: make(map[string]string)}
	if path == "" {
		return store
	}
	file, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return store
	}
	if err != nil {
		return store
	}
	defer file.Close()
	_ = json.NewDecoder(file).Decode(&store.names)
	return store
}

func (s *conversationNameStore) Get(sessionID string) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.names[sessionID]
}

func (s *conversationNameStore) Set(sessionID, name string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if name == "" {
		delete(s.names, sessionID)
	} else {
		s.names[sessionID] = name
	}
	return s.saveLocked()
}

func (s *conversationNameStore) Delete(sessionID string) error {
	return s.Set(sessionID, "")
}

func (s *conversationNameStore) saveLocked() error {
	if s.path == "" {
		return nil
	}
	directory := filepath.Dir(s.path)
	if err := os.MkdirAll(directory, 0o700); err != nil {
		return fmt.Errorf("créer le dossier des noms de conversations : %w", err)
	}
	temporary := fmt.Sprintf("%s.%d.tmp", s.path, os.Getpid())
	file, err := os.OpenFile(temporary, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("écrire les noms de conversations : %w", err)
	}
	encodeErr := json.NewEncoder(file).Encode(s.names)
	closeErr := file.Close()
	if encodeErr != nil || closeErr != nil {
		_ = os.Remove(temporary)
		if encodeErr != nil {
			return fmt.Errorf("encoder les noms de conversations : %w", encodeErr)
		}
		return fmt.Errorf("fermer les noms de conversations : %w", closeErr)
	}
	if err := os.Rename(temporary, s.path); err != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("installer les noms de conversations : %w", err)
	}
	return os.Chmod(s.path, 0o600)
}

func conversationNamesPath() string {
	if configured := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONFIG_DIR")); configured != "" {
		return filepath.Join(configured, "conversation-names.json")
	}
	configHome := strings.TrimSpace(os.Getenv("XDG_CONFIG_HOME"))
	if configHome == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return filepath.Join(".config", "codex-bridge", "conversation-names.json")
		}
		configHome = filepath.Join(home, ".config")
	}
	return filepath.Join(configHome, "codex-bridge", "conversation-names.json")
}
