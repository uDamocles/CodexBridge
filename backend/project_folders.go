package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

type folderEntry struct {
	Name string `json:"name"`
	Path string `json:"path"`
}

func rootsFile() string {
	return filepath.Join(filepath.Dir(sleepSettingsPath()), "project-roots.json")
}

func canonicalFolder(path string) (string, error) {
	if !filepath.IsAbs(path) {
		return "", os.ErrInvalid
	}
	path, err := filepath.EvalSymlinks(path)
	if err != nil {
		return "", err
	}
	info, err := os.Stat(path)
	if err != nil {
		return "", err
	}
	if !info.IsDir() {
		return "", os.ErrInvalid
	}
	return filepath.Clean(path), nil
}

func projectRoots() ([]string, error) {
	data, err := os.ReadFile(rootsFile())
	roots := []string{}
	if errors.Is(err, os.ErrNotExist) {
		home, e := os.UserHomeDir()
		if e != nil {
			return nil, e
		}
		if path, err := canonicalFolder(filepath.Join(home, "projects")); err == nil {
			roots = append(roots, path)
		}
		return roots, nil
	}
	if err != nil {
		return nil, err
	}
	if json.Unmarshal(data, &roots) != nil || roots == nil {
		return nil, os.ErrInvalid
	}
	return roots, nil
}

func saveProjectRoots(roots []string) error {
	return saveProjectPreference(rootsFile(), roots)
}
func saveProjectPreference(path string, value any) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".project-roots-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	err = json.NewEncoder(tmp).Encode(value)
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

// An omitted list reads the settings. An explicit empty list disables discovery.
func (b *brokerServer) handleProjectRoots(w http.ResponseWriter, _ *http.Request, body []byte) {
	var input struct {
		Roots []string `json:"roots"`
	}
	if json.Unmarshal(body, &input) != nil || len(input.Roots) > 64 {
		writeError(w, 400, "invalid roots")
		return
	}
	if input.Roots == nil {
		roots, err := projectRoots()
		if err != nil {
			writeError(w, 500, "invalid roots")
			return
		}
		writeJSON(w, 200, map[string]any{"roots": roots})
		return
	}
	previous, _ := projectRoots()
	known := map[string]bool{}
	for _, p := range previous {
		known[p] = true
	}
	roots := []string{}
	seen := map[string]bool{}
	for _, p := range input.Roots {
		path, err := canonicalFolder(strings.TrimSpace(p))
		// A disconnected volume must not prevent removing another folder.
		if err != nil && known[p] {
			path = p
		} else if err != nil {
			writeError(w, 400, "invalid folder")
			return
		}
		if !seen[path] {
			roots = append(roots, path)
			seen[path] = true
		}
	}
	if saveProjectRoots(roots) != nil {
		writeError(w, 500, "save failed")
		return
	}
	if b.history.version() != "" {
		go b.indexHistory(context.Background(), true)
	}
	writeJSON(w, 200, map[string]any{"roots": roots})
}

func childDirectory(entry os.DirEntry) bool {
	return entry.IsDir() && entry.Type()&os.ModeSymlink == 0 && !strings.HasPrefix(entry.Name(), ".") && utf8.ValidString(entry.Name())
}

func sortFolders(items []folderEntry) {
	sort.Slice(items, func(i, j int) bool {
		a, b := strings.ToLower(items[i].Name), strings.ToLower(items[j].Name)
		if a == b {
			return items[i].Path < items[j].Path
		}
		return a < b
	})
}

// The browser lists directories only. Stay within the host home or an
// explicitly configured root, even when a client supplies its own path.
func (b *brokerServer) handleBrowseFolders(w http.ResponseWriter, r *http.Request, body []byte) {
	var input struct {
		Path string `json:"path"`
	}
	if json.Unmarshal(body, &input) != nil {
		writeError(w, 400, "invalid path")
		return
	}
	roots, err := projectRoots()
	if err != nil {
		writeError(w, 500, "invalid roots")
		return
	}
	if home, err := os.UserHomeDir(); err == nil {
		roots = append(roots, home)
	}
	items := []folderEntry{}
	seen := map[string]bool{}
	for _, root := range roots {
		base, err := canonicalFolder(root)
		if err != nil || seen[base] {
			continue
		}
		seen[base] = true
		if input.Path == "" {
			items = append(items, folderEntry{filepath.Base(base), base})
			continue
		}
		if filepath.Clean(input.Path) != input.Path {
			continue
		}
		rel, err := filepath.Rel(base, input.Path)
		if err != nil || !filepath.IsLocal(rel) {
			continue
		}
		if rel != "." && strings.HasPrefix(rel, ".") {
			continue
		}
		if strings.Contains(rel, string(filepath.Separator)+".") {
			continue
		}
		if resolved, err := canonicalFolder(input.Path); err != nil || resolved != input.Path {
			continue
		}
		dir, err := os.OpenRoot(base)
		if err != nil {
			continue
		}
		defer dir.Close()
		file, err := dir.Open(rel)
		if err != nil {
			continue
		}
		defer file.Close()
		// Resolve only actual directories, never files, devices or symlink aliases.
		parent := ""
		if rel != "." {
			parent = filepath.Dir(input.Path)
		}
		for {
			entries, readErr := file.ReadDir(256)
			for _, entry := range entries {
				if childDirectory(entry) {
					items = append(items, folderEntry{entry.Name(), filepath.Join(input.Path, entry.Name())})
				}
			}
			if errors.Is(readErr, io.EOF) {
				break
			}
			if readErr != nil || len(items) > 10000 || r.Context().Err() != nil {
				writeError(w, 400, "cannot list directory")
				return
			}
		}
		sortFolders(items)
		writeJSON(w, 200, map[string]any{"folders": items, "parent": parent})
		return
	}
	if input.Path != "" {
		writeError(w, 403, "folder unavailable")
		return
	}
	writeJSON(w, 200, map[string]any{"folders": items, "parent": ""})
}

type projectScan struct {
	Projects []folderEntry `json:"projects"`
	Partial  bool          `json:"partial"`
}

func scanFolders(ctx context.Context, roots []string) projectScan {
	result := projectScan{Projects: []folderEntry{}}
	// A project suggestion is exactly one level below a configured root.
	// Never inspect the contents of a child, even for repository markers.
	seen := map[string]bool{}
	for _, root := range roots {
		if ctx.Err() != nil {
			result.Partial = true
			break
		}
		entries, err := os.ReadDir(root)
		if err != nil {
			result.Partial = true
			continue
		}
		for _, item := range entries {
			if !childDirectory(item) {
				continue
			}
			path := filepath.Join(root, item.Name())
			if !seen[path] {
				seen[path] = true
				result.Projects = append(result.Projects, folderEntry{item.Name(), path})
			}
		}
	}
	sortFolders(result.Projects)
	return result
}

func (b *brokerServer) handleProjectScan(w http.ResponseWriter, r *http.Request, _ []byte) {
	if !b.projectScanMu.TryLock() {
		writeError(w, 429, "scan busy")
		return
	}
	defer b.projectScanMu.Unlock()
	roots, err := projectRoots()
	if err != nil {
		writeError(w, 500, "invalid roots")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	writeJSON(w, 200, scanFolders(ctx, roots))
}
