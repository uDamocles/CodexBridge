//go:build !windows

package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

func platformCommand([]string) (bool, error)             { return false, nil }
func detachBroker(cmd *exec.Cmd)                         { cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true} }
func hookExecutable(path string) string                  { return shellQuote(path) }
func readDashboardKey(f *os.File, b []byte) (int, error) { return f.Read(b) }

func configureDashboardTerminal(input *os.File) (func(), error) {
	stateCommand := exec.Command("stty", "-g")
	stateCommand.Stdin = input
	stateOutput, err := stateCommand.Output()
	if err != nil {
		return nil, fmt.Errorf("lire l’état du terminal: %w", err)
	}
	state := strings.TrimSpace(string(stateOutput))
	setup := exec.Command("stty", "-echo", "-icanon", "-isig", "min", "0", "time", "2")
	setup.Stdin = input
	if err := setup.Run(); err != nil {
		return nil, fmt.Errorf("configurer le terminal: %w", err)
	}
	return func() {
		restore := exec.Command("stty", state)
		restore.Stdin = input
		_ = restore.Run()
	}, nil
}

func codexTerminalBinary(cfg config) (string, error) {
	home, _ := os.UserHomeDir()
	for _, candidate := range []string{os.Getenv("CODEX_BRIDGE_TERMINAL_CODEX_BIN"), cfg.RealCodexBinary, os.Getenv("CODEX_REAL_BIN"), "codex", filepath.Join(home, ".local", "bin", "codex"), "/opt/homebrew/bin/codex", "/usr/local/bin/codex"} {
		if candidate == "" {
			continue
		}
		if path, err := exec.LookPath(candidate); err == nil {
			return path, nil
		}
	}
	return "", errors.New("Le programme Codex CLI est introuvable sur la machine.")
}

func (t *codexTerminal) launch(binary, threadID, directory string, cols, rows int) error {
	python, err := exec.LookPath("python3")
	if err != nil {
		return errors.New("Python 3 est requis sur la machine pour le terminal Codex.")
	}
	cmd := exec.Command(python, "-u", "-c", terminalHostScript, binary, "unix://"+consoleSocketPath(), threadID, strconv.Itoa(cols), strconv.Itoa(rows))
	cmd.Dir = filepath.Clean(directory)
	cmd.Env = append(os.Environ(), "TERM=xterm-256color", "COLORTERM=truecolor")
	input, err := cmd.StdinPipe()
	if err != nil {
		return err
	}
	output, err := cmd.StdoutPipe()
	if err != nil {
		_ = input.Close()
		return err
	}
	// Errors and transcript bytes are never logged or written to disk.
	cmd.Stderr = io.Discard
	if err = cmd.Start(); err != nil {
		_ = input.Close()
		_ = output.Close()
		return err
	}
	t.sendInput = func(value any) error { return json.NewEncoder(input).Encode(value) }
	t.closeInput = func() { _ = input.Close() }
	go t.read(output, cmd)
	return nil
}

func (t *codexTerminal) read(output io.ReadCloser, cmd *exec.Cmd) {
	defer close(t.done)
	defer output.Close()
	scanner := bufio.NewScanner(output)
	scanner.Buffer(make([]byte, 4096), 1024*1024)
	hasExit := false
	for scanner.Scan() {
		var frame terminalFrame
		if json.Unmarshal(scanner.Bytes(), &frame) != nil {
			continue
		}
		if frame.Exit != nil {
			hasExit = true
		}
		t.publish(frame)
	}
	err := cmd.Wait()
	if !hasExit {
		code := 0
		if err != nil {
			code = 1
		}
		t.publish(terminalFrame{Exit: &code})
	}
	t.mu.Lock()
	t.closed = true
	t.mu.Unlock()
}
func runDashboardCommand(environmentName, successMessage string) string {
	commandPath := strings.TrimSpace(os.Getenv(environmentName))
	if commandPath == "" {
		return "Commande de gestion indisponible; relancez l’installation."
	}
	command := exec.Command(commandPath)
	command.Env = os.Environ()
	output, err := command.CombinedOutput()
	detail := strings.TrimSpace(string(output))
	if err != nil {
		if detail == "" {
			detail = err.Error()
		}
		return "Échec: " + oneLine(detail)
	}
	if successMessage != "" {
		return successMessage
	}
	return oneLine(detail)
}

func nativeDashboardWidth() int {
	command := exec.Command("stty", "size")
	command.Stdin = os.Stdin
	if output, err := command.Output(); err == nil {
		fields := strings.Fields(string(output))
		if len(fields) == 2 {
			if columns, err := strconv.Atoi(fields[1]); err == nil && columns > 0 {
				return columns
			}
		}
	}
	return 100
}

func hostToken() string { return strings.TrimSpace(os.Getenv("CODEX_BRIDGE_TOKEN")) }
