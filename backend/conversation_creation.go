package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

func (b *brokerServer) handleCreateConversation(w http.ResponseWriter, request *http.Request, body []byte) {
	var input struct {
		Directory string `json:"directory"`
		Name      string `json:"name"`
	}
	if json.Unmarshal(body, &input) != nil {
		writeError(w, 400, "invalid conversation")
		return
	}
	input.Directory, input.Name = strings.TrimSpace(input.Directory), strings.TrimSpace(input.Name)
	if !filepath.IsAbs(input.Directory) || len([]rune(input.Name)) > 80 {
		writeError(w, 400, "Un dossier absolu et un nom de 80 caractères maximum sont requis.")
		return
	}
	info, err := os.Stat(input.Directory)
	if err != nil || !info.IsDir() {
		writeError(w, 400, "Le dossier du projet n’existe pas sur la machine.")
		return
	}
	ctx, cancel := context.WithTimeout(request.Context(), 30*time.Second)
	defer cancel()
	console, err := b.ensureConsole(ctx, input.Directory)
	if err != nil {
		writeError(w, 503, err.Error())
		return
	}
	id, err := console.createConversation(ctx, filepath.Clean(input.Directory), input.Name)
	if err != nil {
		writeError(w, 503, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"sessionId": id})
}

func (b *brokerServer) ensureConsole(ctx context.Context, directory string) (*consoleConnection, error) {
	b.daemonStartMu.Lock()
	defer b.daemonStartMu.Unlock()
	current := func() *consoleConnection {
		b.registry.mu.RLock()
		defer b.registry.mu.RUnlock()
		return b.registry.console
	}
	if console := current(); console != nil {
		return console, nil
	}
	cfg, err := consoleProjectConfig(directory)
	if err != nil {
		return nil, err
	}
	binary, err := codexTerminalBinary(cfg)
	if err != nil {
		return nil, err
	}
	// Start is idempotent and does not restart or reconfigure an existing daemon.
	startup, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	command := exec.CommandContext(startup, binary, "app-server", "daemon", "start")
	command.Dir = directory
	if err := command.Run(); err != nil {
		return nil, errors.New("Le serveur Codex de la machine n’a pas pu démarrer.")
	}
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			if console := current(); console != nil {
				return console, nil
			}
		case <-startup.Done():
			return nil, errors.New("Le serveur Codex de la machine est indisponible.")
		}
	}
}

func (c *consoleConnection) createConversation(ctx context.Context, directory, name string) (string, error) {
	c.operationMu.Lock()
	defer c.operationMu.Unlock()
	cfg, err := consoleProjectConfig(directory)
	if err != nil {
		return "", err
	}
	// Let Codex resolve its own project model, permissions and sandbox defaults.
	raw, err := c.rpc.call(ctx, "thread/start", map[string]any{"cwd": directory})
	if err != nil {
		return "", err
	}
	var result struct {
		Thread          consoleThread `json:"thread"`
		Model           string        `json:"model"`
		ReasoningEffort string        `json:"reasoningEffort"`
	}
	if json.Unmarshal(raw, &result) != nil || result.Thread.ID == "" {
		return "", errors.New("Codex returned an invalid thread")
	}
	id := result.Thread.ID
	session, err := c.registry.register(sessionRegistration{SessionID: id, Source: "console", ProjectID: cfg.ProjectID,
		ProjectName: cfg.ProjectName, ProjectDirectory: directory, HasState: true, ThreadID: id, ProtocolVersion: 3})
	if err != nil {
		return "", err
	}
	c.registry.mu.Lock()
	session.managed, session.console = true, c
	session.canPrompt, session.canInterrupt, session.canApprove = true, true, true
	c.registry.mu.Unlock()
	c.mu.Lock()
	c.joined[id] = true
	c.mu.Unlock()
	session.hub.setModel(result.Model, result.ReasoningEffort)
	// Unlike thread/resume, thread/start does not report a mode. A fresh
	// conversation starts in default mode on servers offering both presets.
	if result.Model != "" {
		presets, err := c.rpc.call(ctx, "collaborationMode/list", map[string]any{})
		var modes struct{ Data []struct{ Mode string } }
		if err == nil && json.Unmarshal(presets, &modes) == nil {
			var plan, normal bool
			for _, preset := range modes.Data {
				plan = plan || preset.Mode == "plan"
				normal = normal || preset.Mode == "default"
			}
			if plan && normal {
				session.hub.setCollaborationMode("default", "")
			}
		}
	}
	session.hub.setConnected(true)
	if name != "" {
		if err := c.registry.renameSession(id, name); err != nil {
			return "", err
		}
	}
	if err := c.registry.persistSession(id, nil); err != nil {
		return "", err
	}
	c.registry.publish(id, bridgeEvent{At: time.Now().UTC(), Kind: "conversation_created"})
	return id, nil
}

// Reattach a console without changing its Bridge classification. The caller
// commits the change after an explicit restore or an accepted prompt.
func (b *brokerServer) resumeArchivedConsole(parent context.Context, id string) error {
	b.registry.mu.RLock()
	session := b.registry.sessions[id]
	if session == nil || session.source != "console" || (!session.nativeArchived && session.console != nil) {
		b.registry.mu.RUnlock()
		return nil
	}
	directory, console := session.cfg.ProjectDirectory, b.registry.console
	b.registry.mu.RUnlock()
	ctx, cancel := context.WithTimeout(parent, 30*time.Second)
	defer cancel()
	if console == nil {
		var err error
		console, err = b.ensureConsole(ctx, directory)
		if err != nil {
			return err
		}
	}
	console.operationMu.Lock()
	defer console.operationMu.Unlock()
	// Mark the native transition before the RPC. Its notification may
	// arrive before the call returns, even if sending subsequently fails.
	b.registry.mu.Lock()
	nativeArchived := session.nativeArchived
	session.nativeArchived = false
	b.registry.mu.Unlock()
	if nativeArchived {
		if _, err := console.rpc.call(ctx, "thread/unarchive", map[string]any{"threadId": id}); err != nil {
			b.registry.mu.Lock()
			session.nativeArchived = true
			b.registry.mu.Unlock()
			return err
		}
		if err := b.registry.persistSession(id, nil); err != nil {
			return err
		}
	}
	b.registry.mu.Lock()
	session.managed = true
	b.registry.mu.Unlock()
	return console.join(ctx, id)
}

func (b *brokerServer) handleArchiveConversation(w http.ResponseWriter, request *http.Request, body []byte) {
	var input struct {
		Archived       *bool `json:"archived"`
		RemoveFavorite bool  `json:"removeFavorite"`
	}
	if json.Unmarshal(body, &input) != nil || input.Archived == nil {
		writeError(w, 400, "archived must be a boolean")
		return
	}
	id := request.PathValue("session")
	var err error
	if handled, historyErr := b.classifyHistory(id, input.Archived, nil, input.RemoveFavorite); handled {
		err = historyErr
	} else if *input.Archived {
		err = b.registry.archiveManually(id, input.RemoveFavorite)
	} else {
		if err = b.resumeArchivedConsole(request.Context(), id); err != nil {
			writeError(w, 503, err.Error())
			return
		}
		err = b.registry.persistSession(id, input.Archived)
	}
	if err != nil {
		switch {
		case errors.Is(err, errFavoriteConfirmation):
			writeError(w, http.StatusConflict, err.Error())
		case err.Error() == "unknown session":
			writeError(w, 404, err.Error())
		default:
			writeError(w, 500, err.Error())
		}
		return
	}
	writeJSON(w, 200, map[string]any{"archived": *input.Archived})
}

func (b *brokerServer) handleFavoriteConversation(w http.ResponseWriter, request *http.Request, body []byte) {
	var input struct {
		Favorite *bool `json:"favorite"`
	}
	if json.Unmarshal(body, &input) != nil || input.Favorite == nil {
		writeError(w, 400, "favorite must be a boolean")
		return
	}
	id := request.PathValue("session")
	handled, err := b.classifyHistory(id, nil, input.Favorite, false)
	if !handled {
		err = b.registry.persistClassification(id, nil, input.Favorite)
	}
	if err != nil {
		if err.Error() == "unknown session" {
			writeError(w, 404, err.Error())
		} else {
			writeError(w, 500, err.Error())
		}
		return
	}
	writeJSON(w, 200, map[string]any{"favorite": *input.Favorite})
}
