package main

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"unicode/utf8"
)

const maxChangedFileBytes = 2 << 20

func (b *brokerServer) handleChangedFileRead(w http.ResponseWriter, request *http.Request, body []byte) {
	var input struct {
		ItemID string `json:"itemId"`
		Path   string `json:"path"`
	}
	if json.Unmarshal(body, &input) != nil || input.ItemID == "" || input.Path == "" {
		writeError(w, http.StatusBadRequest, "invalid file reference")
		return
	}
	session, ok := b.registry.session(request.PathValue("session"))
	if !ok {
		writeError(w, http.StatusNotFound, "unknown session")
		return
	}
	changes := session.hub.fileChangesForItem(input.ItemID)
	if len(changes) == 0 {
		for _, pending := range session.hub.snapshot(0).Approvals {
			if pending.ItemID == input.ItemID {
				changes = pending.FileChanges
				break
			}
		}
	}
	allowed := false
	for _, change := range changes {
		if filepath.Clean(change.Path) == filepath.Clean(input.Path) {
			allowed = true
			break
		}
	}
	// A cached timeline entry can outlive the peer's in-memory event backlog
	// after a restart. In that case the signed request is still confined to
	// regular text files inside this conversation's project by Root.OpenFile.
	if len(changes) > 0 && !allowed {
		writeError(w, http.StatusForbidden, "file is not referenced by this change")
		return
	}
	root, err := filepath.Abs(session.cfg.ProjectDirectory)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid project directory")
		return
	}
	path := input.Path
	if !filepath.IsAbs(path) {
		path = filepath.Join(root, path)
	}
	relative, err := filepath.Rel(root, path)
	if err != nil || relative == ".." || strings.HasPrefix(relative, ".."+string(filepath.Separator)) {
		writeError(w, http.StatusForbidden, "file is outside the project directory")
		return
	}
	// Root.Open prevents traversal and symlink races from escaping the project.
	directory, err := os.OpenRoot(root)
	if err != nil {
		writeError(w, http.StatusNotFound, "project directory is unavailable")
		return
	}
	defer directory.Close()
	file, err := directory.OpenFile(relative, os.O_RDONLY|syscall.O_NONBLOCK, 0)
	if err != nil {
		writeError(w, http.StatusNotFound, "file is unavailable or has been deleted")
		return
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		writeError(w, http.StatusBadRequest, "file is not a regular text file")
		return
	}
	if info.Size() > maxChangedFileBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "file exceeds the 2 MiB display limit")
		return
	}
	content, err := io.ReadAll(io.LimitReader(file, maxChangedFileBytes+1))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "file cannot be read")
		return
	}
	if len(content) > maxChangedFileBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "file exceeds the 2 MiB display limit")
		return
	}
	if !utf8.Valid(content) || strings.ContainsRune(string(content), '\x00') {
		writeError(w, http.StatusUnsupportedMediaType, "file is not UTF-8 text")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"path": input.Path, "content": string(content)})
}

type viewedImageReference struct {
	path, digest string
}

func imageDigest(data []byte) string {
	return fmt.Sprintf("%x", sha256.Sum256(data))
}

// Only an image previously decoded for this conversation may be requested.
// The client supplies a content reference, never a path. Avoid holding the
// registry lock during file I/O and reject replacement files.
func (r *brokerRegistry) viewedImageSource(sessionID, digest string) (string, string) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	session := r.sessions[sessionID]
	if session != nil {
		for i := len(r.events) - 1; i >= 0; i-- {
			event := &r.events[i]
			if event.SessionID == sessionID && event.viewedImage != nil && event.viewedImage.digest == digest {
				return session.cfg.ProjectDirectory, event.viewedImage.path
			}
		}
	}
	return "", ""
}

func (b *brokerServer) handleViewedImageRead(w http.ResponseWriter, request *http.Request, body []byte) {
	var input struct {
		Reference string `json:"reference"`
	}
	if json.Unmarshal(body, &input) != nil || len(input.Reference) != sha256.Size*2 {
		writeError(w, http.StatusBadRequest, "invalid image reference")
		return
	}
	project, path := b.registry.viewedImageSource(request.PathValue("session"), input.Reference)
	data := readViewedImage(project, path)
	if len(data) == 0 || imageDigest(data) != input.Reference {
		writeError(w, http.StatusNotFound, "original image unavailable")
		return
	}
	w.Header().Set("Content-Type", http.DetectContentType(data))
	w.Header().Set("Cache-Control", "no-store")
	_, _ = w.Write(data)
}

// Codex often inspects screenshots in the OS temporary directory rather than
// the workspace. Keep relative paths confined to the session's project.
func readViewedImage(project, path string) []byte {
	if path == "" {
		return nil
	}
	roots := []string{project}
	if filepath.IsAbs(path) {
		roots = append(roots, os.TempDir())
		if runtime.GOOS == "darwin" {
			roots = append(roots, "/private/tmp", "/tmp")
		}
	}
	for _, base := range roots {
		relative := path
		if filepath.IsAbs(path) {
			var err error
			relative, err = filepath.Rel(base, path)
			if err != nil {
				continue
			}
		}
		if !filepath.IsLocal(relative) {
			continue
		}
		root, err := os.OpenRoot(base)
		if err != nil {
			return nil
		}
		defer root.Close()
		info, err := root.Lstat(relative)
		if err != nil || !info.Mode().IsRegular() || info.Size() > maxPromptImageBytes {
			return nil
		}
		f, err := root.OpenFile(relative, os.O_RDONLY|syscall.O_NONBLOCK, 0)
		if err != nil {
			return nil
		}
		defer f.Close()
		info, err = f.Stat()
		if err != nil || !info.Mode().IsRegular() || info.Size() > maxPromptImageBytes {
			return nil
		}
		data, err := io.ReadAll(io.LimitReader(f, maxPromptImageBytes+1))
		if err != nil || len(data) > maxPromptImageBytes {
			return nil
		}
		return data
	}
	return nil
}
