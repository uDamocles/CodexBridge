package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"time"
)

type terminalFrame struct {
	Sequence      int64  `json:"sequence"`
	Data          string `json:"data,omitempty"`
	Exit          *int   `json:"exit,omitempty"`
	Reset         bool   `json:"reset,omitempty"`
	Suspended     bool   `json:"suspended,omitempty"`
	RestoreFailed bool   `json:"restoreFailed,omitempty"`
}

type codexTerminal struct {
	mu            sync.Mutex
	writeMu       sync.Mutex
	id, sessionID string
	// The stream and its ID live across multiple child TUI processes.
	binary, threadID, directory string
	cols, rows                  int
	processDone                 chan struct{}
	suspended                   bool
	sendInput                   func(any) error
	closeInput                  func()
	frames                      []terminalFrame
	bytes                       int
	sequence                    int64
	changed                     chan struct{}
	done                        chan struct{}
	closed                      bool
	lastSeen                    time.Time
}

type terminalManager struct {
	mu    sync.Mutex
	items map[string]*codexTerminal
}

func newTerminalManager() *terminalManager {
	return &terminalManager{items: make(map[string]*codexTerminal)}
}

func terminalDimensions(cols, rows int) bool {
	return cols >= 20 && cols <= 400 && rows >= 4 && rows <= 300
}

func (m *terminalManager) start(sessionID, threadID string, cfg config, cols, rows int) (*codexTerminal, error) {
	if threadID == "" || strings.HasPrefix(threadID, "-") || !terminalDimensions(cols, rows) {
		return nil, errors.New("invalid terminal parameters")
	}
	binary, err := codexTerminalBinary(cfg)
	if err != nil {
		return nil, err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	for id, item := range m.items {
		select {
		case <-item.done:
			delete(m.items, id)
		default:
		}
	}
	if len(m.items) >= 16 {
		return nil, errors.New("Trop de terminaux Codex sont déjà ouverts.")
	}
	t := &codexTerminal{
		id: randomIdentifier(24), sessionID: sessionID,
		binary: binary, threadID: threadID, directory: cfg.ProjectDirectory, cols: cols, rows: rows,
		changed: make(chan struct{}), done: make(chan struct{}), lastSeen: time.Now(),
	}
	if err := t.launch(binary, threadID, cfg.ProjectDirectory, cols, rows); err != nil {
		return nil, err
	}
	m.items[t.id] = t
	go t.expire()
	return t, nil
}

func (t *codexTerminal) publish(frame terminalFrame) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if !t.suspended && !t.closed {
		t.publishLocked(frame)
	}
}

func (t *codexTerminal) publishLocked(frame terminalFrame) {
	t.sequence++
	frame.Sequence = t.sequence
	t.frames = append(t.frames, frame)
	t.bytes += len(frame.Data)
	for t.bytes > 512*1024 && len(t.frames) > 1 {
		t.bytes -= len(t.frames[0].Data)
		t.frames = t.frames[1:]
	}
	close(t.changed)
	t.changed = make(chan struct{})
}

func (t *codexTerminal) send(value map[string]any) error {
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	t.mu.Lock()
	unavailable := t.closed || t.suspended
	t.lastSeen = time.Now()
	t.mu.Unlock()
	if unavailable {
		return errors.New("Le terminal Codex est fermé.")
	}
	if err := t.sendInput(value); err != nil {
		return err
	}
	cols, hasCols := value["cols"].(int)
	rows, hasRows := value["rows"].(int)
	if hasCols && hasRows {
		t.cols, t.rows = cols, rows
	}
	return nil
}

// Process exit and terminal closure are different events during maintenance.
func (t *codexTerminal) processExited(code int) {
	t.mu.Lock()
	defer t.mu.Unlock()
	close(t.processDone)
	if !t.suspended || t.closed {
		t.finishLocked(code, false)
	}
}

func (t *codexTerminal) finishLocked(code int, restoreFailed bool) {
	select {
	case <-t.done:
		return
	default:
	}
	t.closed = true
	t.publishLocked(terminalFrame{Exit: &code, RestoreFailed: restoreFailed})
	close(t.done)
}

func (t *codexTerminal) close() {
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	t.mu.Lock()
	if t.closed {
		t.mu.Unlock()
		return
	}
	t.closed = true
	if t.suspended {
		t.finishLocked(0, false)
		t.mu.Unlock()
		return
	}
	t.mu.Unlock()
	t.closeInput() // Close only this peer, never the Codex daemon.
}

type suspendedTerminal struct {
	terminal *codexTerminal
	stopped  <-chan struct{}
}

// The updater holds the admission gate. Users may still close a terminal.
func (m *terminalManager) suspendForUpdate() []suspendedTerminal {
	m.mu.Lock()
	terminals := make([]*codexTerminal, 0, len(m.items))
	for _, t := range m.items {
		terminals = append(terminals, t)
	}
	m.mu.Unlock()
	var suspended []suspendedTerminal
	for _, t := range terminals {
		t.writeMu.Lock()
		t.mu.Lock()
		if t.closed || t.suspended {
			// A close request may still be draining a process. Wait for it too,
			// but resume() must never reopen a user-closed terminal.
			if t.closed && t.processDone != nil {
				select {
				case <-t.processDone:
				default:
					suspended = append(suspended, suspendedTerminal{t, t.processDone})
				}
			}
			t.mu.Unlock()
			t.writeMu.Unlock()
			continue
		}
		t.suspended = true
		suspended = append(suspended, suspendedTerminal{t, t.processDone})
		t.publishLocked(terminalFrame{Suspended: true})
		t.mu.Unlock()
		t.closeInput()
		t.writeMu.Unlock()
	}
	return suspended
}

func waitForTerminals(ctx context.Context, terminals []suspendedTerminal) bool {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	for _, item := range terminals {
		select {
		case <-item.stopped:
		case <-ctx.Done():
			return false
		}
	}
	return true
}

func (item suspendedTerminal) resume() bool {
	t := item.terminal
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed || !t.suspended || t.processDone != item.stopped {
		return true
	}
	select {
	case <-item.stopped:
	default:
		// Never run two processes for one terminal, even after a stop timeout.
		t.finishLocked(1, true)
		return false
	}
	if _, err := exec.LookPath(t.binary); err != nil || t.launch(t.binary, t.threadID, t.directory, t.cols, t.rows) != nil {
		t.finishLocked(1, true)
		return false
	}
	t.suspended = false
	t.lastSeen = time.Now()
	t.frames = nil
	t.bytes = 0
	t.publishLocked(terminalFrame{Reset: true})
	return true
}

func restoreTerminals(terminals []suspendedTerminal) bool {
	ok := true
	for _, item := range terminals {
		if !item.resume() {
			ok = false
		}
	}
	return ok
}

func (t *codexTerminal) expire() {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-t.done:
			return
		case <-ticker.C:
			t.mu.Lock()
			idle := !t.suspended && time.Since(t.lastSeen) > 10*time.Minute
			t.mu.Unlock()
			if idle {
				t.close()
				return
			}
		}
	}
}

func (m *terminalManager) close() {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, terminal := range m.items {
		terminal.close()
	}
}

func (b *brokerServer) terminal(request *http.Request) (*codexTerminal, bool) {
	b.terminals.mu.Lock()
	defer b.terminals.mu.Unlock()
	t := b.terminals.items[request.PathValue("terminal")]
	return t, t != nil && t.sessionID == request.PathValue("session")
}

func (b *brokerServer) handleTerminalStart(w http.ResponseWriter, r *http.Request, body []byte) {
	var size struct {
		Cols int `json:"cols"`
		Rows int `json:"rows"`
	}
	if json.Unmarshal(body, &size) != nil || !terminalDimensions(size.Cols, size.Rows) {
		writeError(w, 400, "invalid terminal dimensions")
		return
	}
	b.registry.mu.RLock()
	s := b.registry.sessions[r.PathValue("session")]
	available := s != nil && s.console != nil && !s.archived
	var cfg config
	if s != nil {
		cfg = s.cfg
	}
	b.registry.mu.RUnlock()
	if !available {
		writeError(w, 409, "Le terminal nécessite une conversation active du serveur Codex partagé.")
		return
	}
	threadID, _, _ := s.hub.activeTurn()
	t, err := b.terminals.start(s.id, threadID, cfg, size.Cols, size.Rows)
	if err != nil {
		writeError(w, 503, err.Error())
		return
	}
	writeJSON(w, 201, map[string]any{"terminalId": t.id})
}

func (b *brokerServer) handleTerminalInput(w http.ResponseWriter, r *http.Request, body []byte) {
	t, ok := b.terminal(r)
	if !ok {
		writeError(w, 404, "unknown terminal")
		return
	}
	var input struct {
		Data string `json:"data"`
		Cols int    `json:"cols"`
		Rows int    `json:"rows"`
	}
	if json.Unmarshal(body, &input) != nil {
		writeError(w, 400, "invalid terminal input")
		return
	}
	data, err := base64.StdEncoding.DecodeString(input.Data)
	if err != nil || len(data) > 16*1024 || (input.Cols != 0 && !terminalDimensions(input.Cols, input.Rows)) {
		writeError(w, 400, "invalid terminal input")
		return
	}
	value := map[string]any{}
	if input.Data != "" {
		value["data"] = input.Data
	}
	if input.Cols != 0 {
		value["cols"], value["rows"] = input.Cols, input.Rows
	}
	if err := t.send(value); err != nil {
		writeError(w, 409, err.Error())
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}

func (b *brokerServer) handleTerminalClose(w http.ResponseWriter, r *http.Request, _ []byte) {
	t, ok := b.terminal(r)
	if !ok {
		writeError(w, 404, "unknown terminal")
		return
	}
	t.close()
	writeJSON(w, 200, map[string]bool{"closed": true})
}

func (b *brokerServer) handleTerminalEvents(w http.ResponseWriter, r *http.Request, _ []byte) {
	t, ok := b.terminal(r)
	if !ok {
		writeError(w, 404, "unknown terminal")
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, 500, "streaming unavailable")
		return
	}
	since, _ := strconv.ParseInt(r.URL.Query().Get("since"), 10, 64)
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(200)
	flusher.Flush()
	ticker := time.NewTicker(20 * time.Second)
	defer ticker.Stop()
	for {
		t.mu.Lock()
		t.lastSeen = time.Now()
		frames := make([]terminalFrame, 0)
		for _, frame := range t.frames {
			if frame.Sequence > since {
				frames = append(frames, frame)
			}
		}
		if len(frames) > 0 && frames[0].Sequence > since+1 {
			frames[0].Reset = true
		}
		changed := t.changed
		t.mu.Unlock()
		for _, frame := range frames {
			data, _ := json.Marshal(frame)
			if _, err := fmt.Fprintf(w, "data: %s\n\n", data); err != nil {
				return
			}
			flusher.Flush()
			since = frame.Sequence
			if frame.Exit != nil {
				return
			}
		}
		select {
		case <-changed:
		case <-t.done:
			continue // Flush the final frame on the next iteration.
		case <-ticker.C:
			if _, err := io.WriteString(w, ": keepalive\n\n"); err != nil {
				return
			}
			flusher.Flush()
		case <-r.Context().Done():
			return
		}
	}
}
