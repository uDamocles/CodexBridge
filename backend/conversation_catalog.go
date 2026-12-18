package main

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// Only routing and classification metadata is stored here. Credentials, callbacks, prompts and
// transcripts remain outside this catalog.
type conversationRecord struct {
	// Index-only records carry classification, never a live session or its credentials.
	IndexedOnly      bool       `json:"indexedOnly,omitempty"`
	RestoredAt       *time.Time `json:"restoredAt,omitempty"`
	SessionID        string     `json:"sessionId"`
	ProjectID        string     `json:"projectId"`
	ProjectName      string     `json:"projectName"`
	ProjectDirectory string     `json:"projectDirectory"`
	Source           string     `json:"source"`
	ThreadID         string     `json:"threadId"`
	Name             string     `json:"name,omitempty"`
	Archived         bool       `json:"archived"`
	Favorite         bool       `json:"favorite"`
	Managed          bool       `json:"managed"`
	NativeArchived   bool       `json:"nativeArchived,omitempty"`
	// An explicit false distinguishes a star added in Archives from a legacy native archive.
	ClearFavoriteOnRestore *bool     `json:"clearFavoriteOnRestore,omitempty"`
	LastActivity           time.Time `json:"lastActivity"`
	ActivityVerified       bool      `json:"activityVerified,omitempty"`
}

type conversationCatalog struct {
	mu      sync.Mutex
	path    string
	loadErr error
	records map[string]conversationRecord
}

func newConversationCatalog(path string) *conversationCatalog {
	s := &conversationCatalog{path: path, records: make(map[string]conversationRecord)}
	if path == "" {
		return s
	}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return s
	}
	if err == nil {
		err = json.Unmarshal(data, &s.records)
	}
	if err != nil {
		s.loadErr = err
		s.records = make(map[string]conversationRecord)
	}
	if s.records == nil {
		s.records = make(map[string]conversationRecord)
	}
	return s
}

func (s *conversationCatalog) Records() []conversationRecord {
	s.mu.Lock()
	defer s.mu.Unlock()
	values := make([]conversationRecord, 0, len(s.records))
	for _, record := range s.records {
		values = append(values, record)
	}
	return values
}

func (s *conversationCatalog) Set(record conversationRecord) error {
	return s.update("", []conversationRecord{record})
}
func (s *conversationCatalog) Delete(id string) error { return s.update(id, nil) }

func (s *conversationCatalog) lookup(id string) conversationRecord {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.records[id]
}

func (s *conversationCatalog) update(remove string, records []conversationRecord) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.loadErr != nil {
		return s.loadErr
	} // Never overwrite an unreadable catalog.
	next := make(map[string]conversationRecord, len(s.records)+1)
	for key, value := range s.records {
		next[key] = value
	}
	if remove != "" {
		delete(next, remove)
	}
	for _, record := range records {
		next[record.SessionID] = record
	}
	if s.path != "" {
		if err := os.MkdirAll(filepath.Dir(s.path), 0o700); err != nil {
			return err
		}
		f, err := os.CreateTemp(filepath.Dir(s.path), ".conversations-*.tmp")
		if err != nil {
			return err
		}
		defer os.Remove(f.Name())
		err = json.NewEncoder(f).Encode(next)
		if err == nil {
			err = f.Sync()
		}
		closeErr := f.Close()
		if err != nil {
			return err
		}
		if closeErr != nil {
			return closeErr
		}
		if err = os.Rename(f.Name(), s.path); err != nil {
			return err
		}
	}
	s.records = next
	return nil
}

func (r *brokerRegistry) restoreCatalog(catalog *conversationCatalog) {
	r.catalog = catalog
	for _, record := range catalog.Records() {
		if record.IndexedOnly || record.SessionID == "" || record.ProjectDirectory == "" {
			continue
		}
		cfg := config{ProjectID: record.ProjectID, ProjectName: record.ProjectName, ProjectDirectory: record.ProjectDirectory}
		session := &brokerSession{id: record.SessionID, cfg: cfg, hub: newHub(cfg), source: record.Source,
			archived: record.Archived, favorite: record.Favorite, managed: record.Managed, nativeArchived: record.NativeArchived, lastActivity: record.LastActivity, activityVerified: record.ActivityVerified,
			automaticName: record.Name, displayName: r.names.Get(record.SessionID), protocolVersion: 3}
		if record.Archived && record.Favorite {
			session.clearFavoriteOnRestore = record.NativeArchived
			if record.ClearFavoriteOnRestore != nil {
				session.clearFavoriteOnRestore = *record.ClearFavoriteOnRestore
			}
		}
		id := record.SessionID
		session.hub.setPublisher(func(event bridgeEvent) { r.publish(id, event) })
		session.hub.restoreConversationState(record.ThreadID, "", false)
		r.sessions[id] = session
	}
}

func (r *brokerRegistry) persistSession(id string, archived *bool) error {
	return r.persistClassification(id, archived, nil)
}

func (r *brokerRegistry) persistClassification(id string, archived, favorite *bool) error {
	r.catalogMu.Lock()
	defer r.catalogMu.Unlock()
	return r.persistClassificationLocked(id, archived, favorite)
}

// Hold catalogMu from eligibility checks through the durable write. A favorite
// added on another device cannot be lost between the check and the archive.
func (r *brokerRegistry) persistClassificationLocked(id string, archived, favorite *bool) error {
	r.mu.RLock()
	session := r.sessions[id]
	if session == nil {
		r.mu.RUnlock()
		return errors.New("unknown session")
	}
	value := session.archived
	if archived != nil {
		value = *archived
	}
	name := session.displayName
	if name == "" {
		name = session.automaticName
	}
	record := conversationRecord{SessionID: id, ProjectID: session.cfg.ProjectID, ProjectName: session.cfg.ProjectName,
		ProjectDirectory: session.cfg.ProjectDirectory, Source: session.source, Archived: value, Favorite: session.favorite, Managed: session.managed,
		Name: name, LastActivity: session.lastActivity, ActivityVerified: session.activityVerified}
	record.NativeArchived = session.nativeArchived
	clearOnRestore := session.clearFavoriteOnRestore
	if value && !session.archived {
		// A terminal archive cannot ask for confirmation. Defer removing
		// its star until the Bridge commits the actual restore.
		clearOnRestore = record.NativeArchived && session.favorite
	}
	if !value && session.archived {
		record.LastActivity = time.Now().UTC()
		record.ActivityVerified = true
		record.NativeArchived = false
		if clearOnRestore && session.favorite {
			remove := false
			favorite = &remove
		}
	}
	if favorite != nil {
		record.Favorite = *favorite
		if record.Favorite != session.favorite {
			clearOnRestore = false
		}
	}
	if record.Archived && record.Favorite {
		record.ClearFavoriteOnRestore = &clearOnRestore
	}
	r.mu.RUnlock()
	record.ThreadID, _, _ = session.hub.activeTurn()
	if err := r.catalog.Set(record); err != nil {
		return err
	}
	r.mu.Lock()
	if !value && session.archived {
		session.nativeArchived = false
		session.activityVerified = true
	}
	session.archived, session.favorite = record.Archived, record.Favorite
	session.clearFavoriteOnRestore = record.ClearFavoriteOnRestore != nil && clearOnRestore
	if record.LastActivity.After(session.lastActivity) {
		session.lastActivity = record.LastActivity
	}
	r.mu.Unlock()
	if archived != nil {
		r.publish(id, bridgeEvent{At: time.Now().UTC(), Kind: "conversation_archive_changed", Data: mustJSON(map[string]any{"archived": value})})
	}
	if favorite != nil {
		r.publish(id, bridgeEvent{At: time.Now().UTC(), Kind: "conversation_favorite_changed", Data: mustJSON(map[string]any{"favorite": *favorite})})
	}
	return nil
}

const defaultArchiveDays = 14

var errFavoriteConfirmation = errors.New("Confirmez le retrait des favoris avant d’archiver cette conversation.")

func (r *brokerRegistry) archiveManually(id string, confirmed bool) error {
	r.catalogMu.Lock()
	defer r.catalogMu.Unlock()
	r.mu.RLock()
	s := r.sessions[id]
	favorite := s != nil && s.favorite
	r.mu.RUnlock()
	archived := true
	if favorite {
		if !confirmed {
			return errFavoriteConfirmation
		}
		remove := false
		return r.persistClassificationLocked(id, &archived, &remove)
	}
	return r.persistClassificationLocked(id, &archived, nil)
}

func (b *brokerServer) monitorInactivity(ctx context.Context) {
	// Allow live consoles and proxies to restore running turns and approvals
	// after startup before considering the persisted sessions.
	timer := time.NewTimer(time.Minute)
	defer timer.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-timer.C:
			if _, err := b.runArchive(time.Now().UTC(), false); err != nil {
				log.Printf("automatic archive: %v", err)
			}
			timer.Reset(time.Hour)
		}
	}
}

func (r *brokerRegistry) archiveInactive(now time.Time) {
	if days := archiveDays(); days > 0 {
		r.archiveBefore(now.Add(-time.Duration(days) * 24 * time.Hour))
	}
}
func (r *brokerRegistry) archiveBefore(cutoff time.Time) (int, error) {
	var count int
	var failures error
	// Read outside both locks. Recheck old dates against history in case
	// work continued while the service was offline. Legacy catalog dates
	// can also be too recent because they included reconnects.
	r.mu.RLock()
	var ids []string
	wanted := make(map[string]bool)
	for id, s := range r.sessions {
		if s.archived || (s.activityVerified && !s.lastActivity.Before(cutoff)) {
			continue
		}
		ids = append(ids, id)
		if s.source == "console" {
			wanted[id] = true
		}
	}
	r.mu.RUnlock()
	history := consoleHistoryActivity(wanted)
	for _, id := range ids {
		at, found := history[id]
		if found && at.IsZero() {
			continue
		}
		archived, err := r.checkInactivity(id, cutoff, at)
		if archived {
			count++
		}
		if err != nil {
			failures = errors.Join(failures, err)
		}
	}
	return count, failures
}

func (r *brokerRegistry) checkInactivity(id string, cutoff, history time.Time) (bool, error) {
	r.catalogMu.Lock()
	defer r.catalogMu.Unlock()
	r.mu.Lock()
	s := r.sessions[id]
	if s == nil || s.archived {
		r.mu.Unlock()
		return false, nil
	}
	s.hub.mu.RLock()
	busy := s.hub.turnInProgress || len(s.hub.approvals) != 0
	s.hub.mu.RUnlock()
	if busy {
		r.mu.Unlock()
		return false, nil
	}
	// Never move a confirmed prompt, live turn or manual restore backwards.
	correct := !history.IsZero() && (!s.activityVerified || history.After(s.lastActivity))
	if correct {
		s.lastActivity = history
		s.activityVerified = true
	}
	archive := !s.favorite && !s.lastActivity.IsZero() && s.lastActivity.Before(cutoff)
	r.mu.Unlock()
	if !archive && !correct {
		return false, nil
	}
	var change *bool
	if archive {
		change = &archive
	}
	if err := r.persistClassificationLocked(id, change, nil); err != nil {
		return false, err
	}
	if correct {
		r.publish(id, bridgeEvent{At: history, Kind: "conversation_activity_corrected"})
	}
	return archive, nil
}

// A prompt can be accepted before its item is echoed. Both paths use the
// same transition, so only the first one publishes an unarchive event.
func (r *brokerRegistry) recordUserPrompt(id string, at time.Time) {
	r.catalogMu.Lock()
	defer r.catalogMu.Unlock()
	r.mu.Lock()
	s := r.sessions[id]
	if s == nil {
		r.mu.Unlock()
		return
	}
	if at.After(s.lastActivity) {
		s.lastActivity = at
	}
	s.activityVerified = true
	wasArchived := s.archived
	r.mu.Unlock()
	var restore *bool
	if wasArchived {
		value := false
		restore = &value
	}
	if err := r.persistClassificationLocked(id, restore, nil); err != nil {
		log.Printf("preserve accepted prompt activity: %v", err)
	}
}
