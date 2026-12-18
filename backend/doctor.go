package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

// Check the invoking account. Never assume a terminal, a background service
// and a sandboxed client have the same permissions.
func runDoctor(args []string, out io.Writer) error {
	flags := flag.NewFlagSet("doctor", flag.ContinueOnError)
	flags.SetOutput(out)
	skipService := flags.Bool("skip-service", false, "skip live checks when the host is stopped")
	git := flags.Bool("git", false, "check read access to origin in the current trusted repository")
	if err := flags.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return nil
		}
		return err
	}
	if flags.NArg() != 0 {
		return errors.New("usage: doctor [--skip-service] [--git]")
	}
	failures := 0
	check := func(ok, required bool, name, remedy string) {
		if ok {
			fmt.Fprintln(out, "[OK]", name)
			return
		}
		status := "[WARN]"
		if required {
			status = "[FAIL]"
			failures++
		}
		fmt.Fprintln(out, status, name, "—", remedy)
	}
	dir := bridgeConfigDirectory()
	check(doctorWritable(dir, true), true, "Bridge storage read/write access", "Check directory ownership and access. Reinstall as your usual user.")
	addr := envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)
	local := validateHookControlAddress(addr) == nil
	check(local, true, "Local control address", "Use a loopback address such as 127.0.0.1:8786.")
	token, valid := doctorToken(envOr("CODEX_BRIDGE_TOKEN_FILE", filepath.Join(dir, "bridge.token")))
	check(valid, true, "Readable private pairing token", "Restore access to the original bridge.token and restrict it to your account.")
	if !*skipService && local && valid {
		check(doctorHealth(addr, token), true, "Authenticated Bridge API", "Check host status, the control port and the pairing token. Start the host and retry.")
	} else {
		fmt.Fprintln(out, "[SKIP] Live Bridge API")
	}
	if data, err := os.ReadFile(tunnelConfigPath()); *skipService && errors.Is(err, os.ErrNotExist) {
		fmt.Fprintln(out, "[SKIP] WireGuard configuration is created at first start.")
	} else {
		var tunnel tunnelConfig
		check(err == nil && json.Unmarshal(data, &tunnel) == nil && validateTunnelConfig(tunnel) == nil,
			true, "WireGuard configuration", "Check access to wireguard.json and the saved device configuration.")
	}
	bin, err := codexTerminalBinary(config{})
	runnable := err == nil && doctorRun(bin, "app-server", "--help") == nil
	check(runnable, true, "Codex app-server", "Install Codex CLI and check its executable and PATH.")
	if runnable {
		check(doctorRun(bin, "login", "status") == nil, false, "Codex sign-in", "Check codex login status under the account running Codex.")
	}
	home := codexHomeDir()
	check(doctorWritable(home, false), true, "Codex home", "Check CODEX_HOME and its read/write permissions.")
	if runtime.GOOS != "windows" {
		check(doctorRun("python3", "-I", "-c", "import pty, termios") == nil, false, "Interactive terminal", "Install Python 3 with PTY support.")
		check(doctorHooks(home), false, "Codex hook configuration", "Reinstall the host and review /hooks in a new Codex session.")
		fmt.Fprintln(out, "[USER] Check hook approval in /hooks. Installation cannot grant consent.")
	}
	prefs, _, prefErr := loadSleepPreferences(sleepSettingsPath())
	check(prefErr == nil, false, "Host preferences", "Check the format and read access of settings.json.")
	if prefErr == nil && prefs.PreventSleep && sleepInhibitionSupported() {
		_, err := newSleepInhibitionCommand()
		check(err == nil, false, "Sleep prevention tool", "Check caffeinate on macOS or systemd-inhibit on Linux.")
	}
	if !*skipService {
		socket, err := net.DialTimeout("unix", consoleSocketPath(), 2*time.Second)
		if err == nil {
			socket.Close()
		}
		check(err == nil, false, "Codex daemon socket", "Start the Codex daemon under the same account and check CODEX_HOME.")
	}
	credentials, err := loadFirebaseCredentials(pushCredentialsPath())
	if err != nil || credentials != nil || os.Getenv("CODEX_BRIDGE_FIREBASE_CREDENTIALS") != "" {
		check(credentials != nil && err == nil, false, "Optional Firebase credentials", "Check that the configured file is readable and valid.")
	}
	_, err = exec.LookPath("git")
	check(err == nil, *git, "Git executable", "Install Git for repository operations.")
	if *git && err == nil {
		err = doctorRun("git", "-c", "http.followRedirects=false", "ls-remote", "--symref", "origin", "HEAD")
		check(err == nil, true, "Read access to Git origin", doctorGitAdvice(err))
	} else if !*git {
		fmt.Fprintln(out, "[SKIP] Run doctor --git inside a trusted checkout to test origin from that session.")
	}
	if runtime.GOOS == "darwin" {
		fmt.Fprintln(out, "[USER] For LAN access check System Settings > Privacy & Security > Local Network for the requesting app, if listed.")
	}
	fmt.Fprintln(out, "[USER] Approve client notifications, camera and VPN when used. Check UDP reachability separately for remote devices.")
	if failures > 0 {
		return fmt.Errorf("%d required check(s) failed", failures)
	}
	return nil
}

func doctorWritable(dir string, private bool) bool {
	if dir == "" {
		return false
	}
	info, err := os.Stat(dir)
	if err != nil || !info.IsDir() || (private && runtime.GOOS != "windows" && info.Mode().Perm()&0077 != 0) {
		return false
	}
	d, err := os.Open(dir)
	if err != nil {
		return false
	}
	_, err = d.ReadDir(1)
	d.Close()
	if err != nil && !errors.Is(err, io.EOF) {
		return false
	}
	probe, err := os.CreateTemp(dir, ".bridge-check-*")
	if err != nil {
		return false
	}
	_, writeErr := probe.WriteString("ok")
	closeErr := probe.Close()
	return os.Remove(probe.Name()) == nil && writeErr == nil && closeErr == nil
}

func doctorToken(path string) (string, bool) {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || (runtime.GOOS != "windows" && info.Mode().Perm()&0077 != 0) {
		return "", false
	}
	raw, err := os.ReadFile(path)
	token := strings.TrimSpace(string(raw))
	return token, err == nil && len(token) >= 32
}

func doctorHealth(addr, token string) bool {
	if validateHookControlAddress(addr) != nil {
		return false
	}
	req, err := http.NewRequest(http.MethodGet, "http://"+addr+"/internal/healthz", nil)
	if err != nil {
		return false
	}
	req.Header.Set("Authorization", "Bearer "+token)
	client := &http.Client{Timeout: 4 * time.Second, Transport: &http.Transport{DisableKeepAlives: true},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	res, err := client.Do(req)
	if err != nil {
		return false
	}
	defer res.Body.Close()
	var health struct {
		OK         bool
		APIVersion int
	}
	return res.StatusCode == http.StatusOK && json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&health) == nil && health.OK && health.APIVersion == 2
}

func doctorHooks(home string) bool {
	raw, err := os.ReadFile(filepath.Join(home, "hooks.json"))
	var file struct {
		Hooks map[string][]struct{ Hooks []struct{ Command string } }
	}
	if err != nil || json.Unmarshal(raw, &file) != nil {
		return false
	}
	for _, event := range []string{"PreToolUse", "SessionStart", "UserPromptSubmit", "Stop", "Interrupt", "SessionEnd", "PermissionRequest"} {
		marker := " hook console --token-file "
		if event == "PreToolUse" {
			marker = " hook silent --settings "
		}
		found := false
		for _, group := range file.Hooks[event] {
			for _, handler := range group.Hooks {
				if strings.Contains(handler.Command, marker) {
					found = true
				}
			}
		}
		if !found {
			return false
		}
	}
	return true
}

func doctorRun(binary string, args ...string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, binary, args...)
	cmd.WaitDelay = time.Second
	cmd.Env = append(os.Environ(), "GIT_TERMINAL_PROMPT=0", "GCM_INTERACTIVE=never", "LC_ALL=C")
	// Never print command output: Git errors may include a URL with credentials.
	_, err := cmd.Output()
	return err
}

func doctorGitAdvice(err error) string {
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		message := strings.ToLower(string(exit.Stderr))
		switch {
		case strings.Contains(message, "connect to"), strings.Contains(message, "no route"), strings.Contains(message, "resolve host"), strings.Contains(message, "connection refused"):
			return "Check local network access, VPN, DNS and the server port in this session."
		case strings.Contains(message, "authentication"), strings.Contains(message, "username"), strings.Contains(message, "permission denied"), strings.Contains(message, "403"):
			return "Check the Git credential manager and repository access in this session."
		}
	}
	return "Check origin and run git ls-remote --symref origin HEAD in this session."
}
