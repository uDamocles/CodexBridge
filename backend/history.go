package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"
)

// Keep the Codex index separate from live sessions. Listing a thread must
// never subscribe, create a hub, change a timestamp or trigger archiving.
type historyEntry struct {
	ID        string `json:"id"`
	Directory string `json:"directory"`
	Project   string `json:"project"`
	Name      string `json:"name"`
	Updated   int64  `json:"updated"`
	Archived  bool   `json:"archived,omitempty"`
	Favorite  bool   `json:"favorite,omitempty"`
	busy      bool
}
type historyIndex struct {
	scan     sync.Mutex
	mu       sync.RWMutex
	entries  []historyEntry
	revision string
	failed   bool
}

func (h *historyIndex) version() string {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.revision
}

func inProjectRoots(path string, roots []string) bool {
	if !filepath.IsAbs(path) {
		return false
	}
	for _, root := range roots {
		if rel, e := filepath.Rel(root, path); e == nil && filepath.IsLocal(rel) {
			return true
		}
	}
	return false
}

func readHistoryIndex(ctx context.Context, c *consoleConnection, roots []string) ([]historyEntry, error) {
	params := map[string]any{"limit": 100, "archived": false, "sortKey": "updated_at", "useStateDbOnly": true, "sourceKinds": []string{"cli", "vscode", "appServer"}}
	entries := []historyEntry{}
	seen := map[string]bool{}
	cursors := map[string]bool{}
	projects := map[string]string{}
	for {
		raw, err := c.rpc.call(ctx, "thread/list", params)
		if err != nil {
			return nil, err
		}
		var page struct {
			Data []struct {
				ID        string `json:"id"`
				CWD       string `json:"cwd"`
				Name      string `json:"name"`
				Updated   int64  `json:"updatedAt"`
				Ephemeral bool   `json:"ephemeral"`
				Status    struct {
					Type string `json:"type"`
				} `json:"status"`
			} `json:"data"`
			Next string `json:"nextCursor"`
		}
		if json.Unmarshal(raw, &page) != nil || page.Data == nil || (page.Next != "" && cursors[page.Next]) {
			return nil, errors.New("invalid history page")
		}
		for _, thread := range page.Data {
			if thread.ID == "" || seen[thread.ID] || thread.Ephemeral || !inProjectRoots(thread.CWD, roots) {
				continue
			}
			dir := filepath.Clean(thread.CWD)
			if _, ok := projects[dir]; !ok {
				real, err := canonicalFolder(dir)
				if err != nil || !inProjectRoots(real, roots) {
					projects[dir] = ""
				} else {
					projects[dir] = filepath.Base(real)
				}
			}
			if projects[dir] == "" {
				continue
			}
			seen[thread.ID] = true
			entries = append(entries, historyEntry{ID: thread.ID, Directory: dir, Project: projects[dir], Name: consoleConversationTitle(thread.Name), Updated: thread.Updated, busy: thread.Status.Type == "active"})
		}
		if page.Next == "" {
			break
		}
		cursors[page.Next] = true
		params["cursor"] = page.Next
	}
	sort.SliceStable(entries, func(i, j int) bool { return entries[i].Updated > entries[j].Updated })
	return entries, nil
}

func (b *brokerServer) indexHistory(parent context.Context, reset bool) {
	h := &b.history
	h.scan.Lock()
	defer h.scan.Unlock()
	ctx, cancel := context.WithTimeout(parent, 35*time.Second)
	defer cancel()
	roots, err := projectRoots()
	entries := []historyEntry{}
	if err == nil && len(roots) > 0 {
		// The listing uses a separate socket to leave live approvals responsive.
		var reader *consoleConnection
		reader, err = connectConsole(ctx, newBrokerRegistry(), consoleSocketPath())
		if err != nil {
			if home, e := os.UserHomeDir(); e == nil {
				if _, e = b.ensureConsole(ctx, home); e == nil {
					reader, err = connectConsole(ctx, newBrokerRegistry(), consoleSocketPath())
				}
			}
		}
		if err == nil {
			defer reader.ws.Close()
			entries, err = readHistoryIndex(ctx, reader, roots)
		}
	}
	h.mu.Lock()
	if err == nil || reset {
		h.entries = entries
	}
	h.failed = err != nil
	version := randomIdentifier(12)
	h.revision = version
	h.mu.Unlock()
	b.registry.publish("", bridgeEvent{At: time.Now().UTC(), Kind: "history_updated", Text: version})
}

func (b *brokerServer) handleHistory(w http.ResponseWriter, r *http.Request, body []byte) {
	var req struct {
		Offset  int    `json:"offset"`
		Refresh bool   `json:"refresh"`
		Version string `json:"version"`
	}
	if json.Unmarshal(body, &req) != nil || req.Offset < 0 {
		writeError(w, 400, "invalid history request")
		return
	}
	if req.Refresh {
		b.indexHistory(r.Context(), false)
	}
	h := &b.history
	h.mu.RLock()
	entries, version, failed := h.entries, h.revision, h.failed
	if req.Offset > len(entries) || (req.Offset > 0 && version != req.Version) {
		h.mu.RUnlock()
		writeError(w, 409, "history changed")
		return
	}
	end := min(len(entries), req.Offset+100)
	page := append([]historyEntry{}, entries[req.Offset:end]...)
	for i, entry := range page {
		if record := b.registry.catalog.lookup(entry.ID); record.IndexedOnly {
			page[i].Archived, page[i].Favorite = record.Archived, record.Favorite
		}
	}
	h.mu.RUnlock()
	writeJSON(w, 200, map[string]any{"entries": page, "version": version, "failed": failed, "more": end < len(entries)})
}

// An IntelliJ proxy has a transient session ID distinct from the Codex
// thread ID. Route to the live owner instead of starting another executor.
func (r *brokerRegistry) liveOwner(threadID string) string {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for id, s := range r.sessions {
		s.hub.mu.RLock()
		same := s.hub.threadID == threadID
		live := s.hub.connected
		s.hub.mu.RUnlock()
		if same && ((s.source == "console" && s.console != nil) || (s.source != "console" && live && time.Since(s.lastSeen) <= registrationStaleAfter)) {
			return id
		}
	}
	return ""
}

func (b *brokerServer) handleHistoryResume(w http.ResponseWriter, r *http.Request, body []byte) {
	var input struct {
		ID string `json:"id"`
	}
	if json.Unmarshal(body, &input) != nil || input.ID == "" {
		writeError(w, 400, "invalid thread")
		return
	}
	var entry historyEntry
	b.history.mu.RLock()
	for _, item := range b.history.entries {
		if item.ID == input.ID {
			entry = item
			break
		}
	}
	b.history.mu.RUnlock()
	roots, err := projectRoots()
	dir, e := canonicalFolder(entry.Directory)
	if entry.ID == "" || err != nil || e != nil || !inProjectRoots(dir, roots) {
		writeError(w, 404, "Conversation indisponible")
		return
	}
	reply := func(id string) { writeJSON(w, 200, map[string]string{"sessionId": id}) }
	if owner := b.registry.liveOwner(entry.ID); owner != "" {
		reply(owner)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	c, err := b.ensureConsole(ctx, dir)
	if err != nil {
		writeError(w, 503, "Conversation indisponible")
		return
	}
	c.operationMu.Lock()
	defer c.operationMu.Unlock()
	if owner := b.registry.liveOwner(entry.ID); owner != "" {
		reply(owner)
		return
	}
	if err = c.joinThread(ctx, entry.ID, dir); err != nil {
		writeError(w, 409, "Conversation indisponible")
		return
	}
	if owner := b.registry.liveOwner(entry.ID); owner != "" {
		reply(owner)
		return
	}
	writeError(w, 409, "Conversation indisponible")
}

// Page through earlier turns without rebroadcasting them to other devices.
func (b *brokerServer) handleEarlierTurns(w http.ResponseWriter, r *http.Request, body []byte) {
	var input struct {
		Cursor string `json:"cursor"`
	}
	if json.Unmarshal(body, &input) != nil || len(input.Cursor) > 4096 {
		writeError(w, 400, "invalid cursor")
		return
	}
	id := r.PathValue("session")
	b.registry.mu.RLock()
	s := b.registry.sessions[id]
	available := s != nil && s.source == "console" && s.console != nil
	b.registry.mu.RUnlock()
	if !available {
		writeError(w, 404, "Conversation indisponible")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	reader, err := connectConsole(ctx, newBrokerRegistry(), consoleSocketPath())
	if err != nil {
		writeError(w, 503, "Conversation indisponible")
		return
	}
	defer reader.ws.Close()
	params := map[string]any{"threadId": id, "limit": 5, "itemsView": "summary", "sortDirection": "desc"}
	if input.Cursor != "" {
		params["cursor"] = input.Cursor
	}
	raw, err := reader.rpc.call(ctx, "thread/turns/list", params)
	var page struct {
		Data []consoleTurn `json:"data"`
		Next string        `json:"nextCursor"`
	}
	if err != nil || json.Unmarshal(raw, &page) != nil || page.Data == nil {
		writeError(w, 503, "Conversation indisponible")
		return
	}
	budget := 512 << 10
	for i := range page.Data {
		turn := &page.Data[i]
		if turn.ID != "" && budget > 0 {
			reader.readTurnHistory(ctx, id, turn, 8, &budget)
		}
	}
	// Use an isolated hub for the same replay and redaction rules as a resume.
	temp := newHub(config{})
	temp.hydrateConsole(consoleThread{ID: id}, page.Data, 0)
	writeJSON(w, 200, map[string]any{"events": temp.snapshot(0).Events, "cursor": page.Next})
}

// The index and live sessions can overlap, including an IDE proxy whose
// session ID differs from the native thread ID. Only one owner may classify it.
func (b *brokerServer) updateIndexed(change func(historyEntry, *conversationRecord) (bool, error)) (int, error) {
	h, r := &b.history, b.registry
	h.mu.Lock()
	defer h.mu.Unlock()
	r.catalogMu.Lock()
	defer r.catalogMu.Unlock()
	r.mu.RLock()
	owned := map[string]bool{}
	for id, s := range r.sessions {
		owned[id] = true
		thread, _, _ := s.hub.activeTurn()
		owned[thread] = true
	}
	var changes []conversationRecord
	for _, entry := range h.entries {
		if owned[entry.ID] {
			continue
		}
		record := r.catalog.lookup(entry.ID)
		if record.SessionID != "" && !record.IndexedOnly {
			continue
		}
		record.SessionID, record.IndexedOnly = entry.ID, true
		changed, err := change(entry, &record)
		if err != nil {
			r.mu.RUnlock()
			return 0, err
		}
		if changed {
			changes = append(changes, record)
		}
	}
	if len(changes) == 0 {
		r.mu.RUnlock()
		return 0, nil
	}
	// Prevent a simultaneous registration from inheriting stale flags.
	err := r.catalog.update("", changes)
	r.mu.RUnlock()
	if err != nil {
		return 0, err
	}
	h.revision = randomIdentifier(12)
	r.publish("", bridgeEvent{At: time.Now().UTC(), Kind: "history_updated", Text: h.revision})
	return len(changes), nil
}

func (b *brokerServer) classifyHistory(id string, archive, favorite *bool, confirmed bool) (bool, error) {
	if _, ok := b.registry.session(id); ok {
		return false, nil
	}
	handled := false
	_, err := b.updateIndexed(func(entry historyEntry, record *conversationRecord) (bool, error) {
		if entry.ID != id {
			return false, nil
		}
		handled = true
		if favorite != nil {
			record.Favorite = *favorite
		}
		if archive != nil {
			if *archive && record.Favorite {
				if !confirmed {
					return false, errFavoriteConfirmation
				}
				record.Favorite = false
			}
			if !*archive && record.Archived {
				now := time.Now().UTC()
				record.RestoredAt = &now
			}
			record.Archived = *archive
		}
		return true, nil
	})
	return handled, err
}

func (b *brokerServer) archiveIndexed(cutoff time.Time) (int, error) {
	h := &b.history
	h.mu.RLock()
	wanted := map[string]bool{}
	for _, entry := range h.entries {
		if !entry.busy && !b.registry.catalog.lookup(entry.ID).Archived {
			wanted[entry.ID] = true
		}
	}
	h.mu.RUnlock()
	// Never start a session, resume a thread or alter a Codex rollout to archive it.
	activity := consoleHistoryActivity(wanted)
	return b.updateIndexed(func(entry historyEntry, record *conversationRecord) (bool, error) {
		if !wanted[entry.ID] || entry.busy || record.Archived || record.Favorite ||
			(record.RestoredAt != nil && !record.RestoredAt.Before(cutoff)) {
			return false, nil
		}
		at, found := activity[entry.ID]
		if !found && entry.Updated > 0 {
			at = time.Unix(entry.Updated, 0)
		}
		if at.IsZero() || !at.Before(cutoff) {
			return false, nil
		}
		record.Archived = true
		record.LastActivity = at.UTC()
		return true, nil
	})
}

type archivePolicy struct {
	Mode  string `json:"mode"`
	Delay int    `json:"delay"`
}

func (p archivePolicy) valid() bool {
	return p.Delay >= 1 && p.Delay <= 3650 && (p.Mode == "automatic" || p.Mode == "manual" || p.Mode == "never")
}
func (p archivePolicy) days() int {
	if p.Mode == "automatic" {
		return p.Delay
	}
	return 0
}
func archiveSettingsPath() string {
	return filepath.Join(filepath.Dir(sleepSettingsPath()), "archive-days.json")
}
func readArchivePolicy() (archivePolicy, error) {
	data, err := os.ReadFile(archiveSettingsPath())
	if errors.Is(err, os.ErrNotExist) {
		return archivePolicy{"automatic", defaultArchiveDays}, nil
	}
	if err != nil {
		return archivePolicy{}, err
	}
	var p archivePolicy
	if json.Unmarshal(data, &p) == nil && p.valid() {
		return p, nil
	}
	// Backward compatibility with the original integer-only preference.
	var days *int
	if json.Unmarshal(data, &days) == nil && days != nil && *days >= 0 && *days <= 3650 {
		if *days == 0 {
			return archivePolicy{"never", defaultArchiveDays}, nil
		}
		return archivePolicy{"automatic", *days}, nil
	}
	return archivePolicy{}, errors.New("invalid archive settings")
}
func archiveDays() int { p, _ := readArchivePolicy(); return p.days() }

func (b *brokerServer) runArchive(now time.Time, manual bool) (int, error) {
	b.archiveMu.Lock()
	defer b.archiveMu.Unlock()
	p, err := readArchivePolicy()
	if err != nil {
		return 0, err
	}
	if manual && p.Mode != "manual" {
		return 0, errors.New("manual mode required")
	}
	if !manual && p.Mode != "automatic" {
		return 0, nil
	}
	cutoff := now.Add(-time.Duration(p.Delay) * 24 * time.Hour)
	live, err := b.registry.archiveBefore(cutoff)
	indexed, indexErr := b.archiveIndexed(cutoff)
	return live + indexed, errors.Join(err, indexErr)
}

func (b *brokerServer) handleArchiveDays(w http.ResponseWriter, _ *http.Request, body []byte) {
	var req struct {
		Days *int   `json:"days"`
		Mode string `json:"mode"`
		Run  bool   `json:"run"`
	}
	if json.Unmarshal(body, &req) != nil || (req.Run && (req.Days != nil || req.Mode != "")) || (req.Mode != "" && req.Days == nil) {
		writeError(w, 400, "invalid archive request")
		return
	}
	count := 0
	if req.Run {
		var err error
		count, err = b.runArchive(time.Now().UTC(), true)
		if err != nil {
			writeError(w, 409, "archive unavailable")
			return
		}
	}
	b.archiveMu.Lock()
	defer b.archiveMu.Unlock()
	if req.Days != nil {
		p := archivePolicy{req.Mode, *req.Days}
		if p.Mode == "" {
			p.Mode = "automatic"
			if p.Delay == 0 {
				p = archivePolicy{"never", defaultArchiveDays}
			}
		}
		if !p.valid() {
			writeError(w, 400, "invalid archive delay")
			return
		}
		if err := saveProjectPreference(archiveSettingsPath(), p); err != nil {
			writeError(w, 500, "save failed")
			return
		}
	}
	p, err := readArchivePolicy()
	if err != nil {
		writeError(w, 500, "archive settings unavailable")
		return
	}
	writeJSON(w, 200, map[string]any{"days": p.days(), "mode": p.Mode, "delay": p.Delay, "count": count})
}
