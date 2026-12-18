package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

func detachBroker(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: windows.CREATE_NEW_PROCESS_GROUP | windows.CREATE_NO_WINDOW}
}

func hookExecutable(path string) string { return "& " + shellQuote(path) }

func hostToken() string {
	if token := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_TOKEN")); token != "" {
		return token
	}
	data, err := os.ReadFile(filepath.Join(bridgeConfigDirectory(), "bridge.token"))
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(data))
}

// A per-user installation must never give other Windows accounts access to
// the bridge token, WireGuard keys, local transcripts or device list.
func windowsPrivateDirectory(path string) error {
	if !filepath.IsAbs(path) {
		return errors.New("configuration directory must be absolute")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		return err
	}
	sd, err := windows.SecurityDescriptorFromString("D:P(A;OICI;FA;;;" + user.User.Sid.String() + ")(A;OICI;FA;;;SY)")
	if err != nil {
		return err
	}
	name, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return err
	}
	sa := windows.SecurityAttributes{SecurityDescriptor: sd}
	sa.Length = uint32(unsafe.Sizeof(sa))
	if err = windows.CreateDirectory(name, &sa); err != nil && !errors.Is(err, windows.ERROR_ALREADY_EXISTS) {
		return err
	}
	info, err := os.Lstat(path)
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return errors.New("invalid host configuration directory")
	}
	return nil
}

// Resolve a real executable even for npm installations where codex.cmd is
// the launcher. Never pass project paths or conversation IDs to cmd.exe.
func codexTerminalBinary(_ config) (string, error) {
	for _, key := range []string{"CODEX_BRIDGE_TERMINAL_CODEX_BIN", "CODEX_REAL_BIN"} {
		if val := os.Getenv(key); val != "" {
			if !filepath.IsAbs(val) || !strings.EqualFold(filepath.Ext(val), ".exe") {
				return "", fmt.Errorf("%s must be an absolute path to codex.exe", key)
			}
			return exec.LookPath(val)
		}
	}
	if binary, err := exec.LookPath("codex.exe"); err == nil {
		return binary, nil
	}
	if wrapper, err := exec.LookPath("codex.cmd"); err == nil {
		root := filepath.Join(filepath.Dir(wrapper), "node_modules", "@openai", "codex")
		arch, target := "x64", "x86_64-pc-windows-msvc"
		if runtime.GOARCH == "arm64" {
			arch, target = "arm64", "aarch64-pc-windows-msvc"
		}
		pkg := "codex-win32-" + arch
		for _, dir := range []string{root, filepath.Join(root, "node_modules", "@openai", pkg), filepath.Join(filepath.Dir(root), pkg)} {
			if p, err := exec.LookPath(filepath.Join(dir, "vendor", target, "codex", "codex.exe")); err == nil {
				return p, nil
			}
		}
	}
	return "", errors.New("codex.exe not found. Install Codex CLI or set CODEX_REAL_BIN to its absolute path")
}

func platformCommand(args []string) (bool, error) {
	if len(args) == 0 {
		args = []string{"help"}
	}
	if err := validateHookControlAddress(envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)); err != nil {
		return true, err
	}
	switch args[0] {
	case "help", "--help", "-h":
		fmt.Println("Codex Bridge Host for Windows\n  codex-bridge.exe install [--no-start]\n  codex-bridge.exe doctor [--git] [--skip-service]\n  codex-bridge.exe start | status | restart | stop | dashboard | configure-codex\nRun as your regular Windows user. Keep this folder in place.")
	case "install":
		if len(args) > 2 || len(args) == 2 && args[1] != "--no-start" {
			return true, errors.New("usage: codex-bridge.exe install [--no-start]")
		}
		if windows.GetCurrentProcessToken().IsElevated() {
			return true, errors.New("run the installer in a non-elevated terminal")
		}
		binary, err := codexTerminalBinary(config{})
		if err != nil {
			return true, err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		if err := exec.CommandContext(ctx, binary, "app-server", "daemon", "--help").Run(); err != nil {
			return true, fmt.Errorf("Codex CLI with app-server daemon required: %w", err)
		}
		if err := installWindowsHost(); err != nil {
			return true, err
		}
		if len(args) == 1 {
			if err := windowsStart(); err != nil {
				return true, err
			}
			if err := runDoctor(nil, os.Stdout); err != nil {
				return true, err
			}
		} else if err := runDoctor([]string{"--skip-service"}, os.Stdout); err != nil {
			return true, err
		}
		fmt.Println("Windows host configured. Run codex-bridge.exe dashboard to pair a client.")
	case "start":
		return true, windowsStart()
	case "stop":
		return true, windowsStop()
	case "restart":
		if err := windowsStop(); err != nil {
			return true, err
		}
		return true, windowsStart()
	case "status":
		if !windowsHealthy() {
			return true, errors.New("Codex Bridge is not responding. Check the configuration and run start")
		}
		fmt.Println("Codex Bridge is running on", envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress))
	case "doctor", "dashboard", "hook", "phone", "notify-eilik", "configure-codex":
		return false, nil
	case "broker":
		for {
			err := runBroker()
			if !errors.Is(err, errBrokerRestartRequested) {
				return true, err
			}
		}
	default:
		return true, errors.New("unknown command. Run codex-bridge.exe help")
	}
	return true, nil
}

func installWindowsHost() error {
	dir := bridgeConfigDirectory()
	if err := windowsPrivateDirectory(dir); err != nil {
		return err
	}
	path := filepath.Join(dir, "bridge.token")
	// Exclusive creation preserves existing client pairings during an upgrade.
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err == nil {
		var token [32]byte
		rand.Read(token[:])
		_, err = f.WriteString(hex.EncodeToString(token[:]))
		closeErr := f.Close()
		if err != nil {
			return err
		}
		if closeErr != nil {
			return closeErr
		}
	} else if !errors.Is(err, os.ErrExist) {
		return err
	}
	data, err := os.ReadFile(path)
	if err != nil || len(strings.TrimSpace(string(data))) < 32 {
		return errors.New("missing or invalid bridge.token")
	}
	return nil
}

func windowsControl(method, path string) error {
	addr := envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)
	if err := validateHookControlAddress(addr); err != nil {
		return err
	}
	token := hostToken()
	if len(token) < 32 {
		return errors.New("run codex-bridge.exe install first")
	}
	req, err := http.NewRequest(method, "http://"+addr+path, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	client := http.Client{Timeout: 5 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	res, err := client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if method == http.MethodGet {
		var health struct {
			OK         bool `json:"ok"`
			APIVersion int  `json:"apiVersion"`
		}
		if res.StatusCode != http.StatusOK || json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&health) != nil || !health.OK || health.APIVersion != 2 {
			return errors.New("invalid Codex Bridge health response")
		}
	} else if res.StatusCode != http.StatusAccepted {
		return errors.New(res.Status)
	}
	return nil
}

func windowsHealthy() bool { return windowsControl("GET", "/internal/healthz") == nil }

func windowsStart() error {
	if windows.GetCurrentProcessToken().IsElevated() {
		return errors.New("start Codex Bridge without administrator privileges")
	}
	if err := validateHookControlAddress(envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)); err != nil {
		return err
	}
	if len(hostToken()) < 32 {
		return errors.New("run codex-bridge.exe install first")
	}
	if err := windowsControl("GET", "/internal/healthz"); err == nil {
		return nil
	} else if !errors.Is(err, windows.WSAECONNREFUSED) {
		return fmt.Errorf("check the local Bridge port and token before starting: %w", err)
	}
	binary, err := codexTerminalBinary(config{})
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	daemon := exec.CommandContext(ctx, binary, "app-server", "daemon", "start")
	daemon.Stderr = os.Stderr
	if err := daemon.Run(); err != nil {
		return fmt.Errorf("start Codex daemon: %w", err)
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	logFile, err := os.OpenFile(filepath.Join(bridgeConfigDirectory(), "broker.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return err
	}
	defer logFile.Close()
	cmd := exec.Command(self, "broker")
	cmd.Env = append(os.Environ(), "CODEX_REAL_BIN="+binary)
	cmd.Stdout, cmd.Stderr = logFile, logFile
	detachBroker(cmd)
	if err = cmd.Start(); err != nil {
		return err
	}
	defer cmd.Process.Release()
	for deadline := time.Now().Add(15 * time.Second); time.Now().Before(deadline); {
		if windowsHealthy() {
			fmt.Println("Codex Bridge is running.")
			return nil
		}
		time.Sleep(150 * time.Millisecond)
	}
	return errors.New("startup failed. Check broker.log in the host configuration directory")
}

func windowsStop() error {
	if err := windowsControl("POST", "/internal/v1/stop"); err != nil {
		if errors.Is(err, syscall.Errno(windows.WSAECONNREFUSED)) {
			return nil
		}
		return err
	}
	for deadline := time.Now().Add(15 * time.Second); time.Now().Before(deadline); {
		if err := windowsControl("GET", "/internal/healthz"); errors.Is(err, windows.WSAECONNREFUSED) {
			return nil
		}
		time.Sleep(150 * time.Millisecond)
	}
	return errors.New("host did not stop in time")
}

func runDashboardCommand(name, success string) string {
	var err error
	switch name {
	case "CODEX_BRIDGE_START_COMMAND":
		err = windowsStart()
	case "CODEX_BRIDGE_STOP_COMMAND":
		err = windowsStop()
	default:
		return "Commande inconnue."
	}
	if err != nil {
		return err.Error()
	}
	return success
}

func configureDashboardTerminal(input *os.File) (func(), error) {
	in, out := windows.Handle(input.Fd()), windows.Handle(os.Stdout.Fd())
	var i, o uint32
	if err := windows.GetConsoleMode(in, &i); err != nil {
		return nil, err
	}
	if err := windows.GetConsoleMode(out, &o); err != nil {
		return nil, err
	}
	if err := windows.SetConsoleMode(out, o|windows.ENABLE_VIRTUAL_TERMINAL_PROCESSING); err != nil {
		return nil, err
	}
	restore := func() { windows.SetConsoleMode(in, i); windows.SetConsoleMode(out, o) }
	if err := windows.SetConsoleMode(in, i&^(windows.ENABLE_LINE_INPUT|windows.ENABLE_ECHO_INPUT|windows.ENABLE_PROCESSED_INPUT|windows.ENABLE_MOUSE_INPUT|windows.ENABLE_WINDOW_INPUT)); err != nil {
		restore()
		return nil, err
	}
	return restore, nil
}
func nativeDashboardWidth() int {
	var info windows.ConsoleScreenBufferInfo
	if windows.GetConsoleScreenBufferInfo(windows.Handle(os.Stdout.Fd()), &info) != nil {
		return 100
	}
	return int(info.Window.Right-info.Window.Left) + 1
}
func readDashboardKey(input *os.File, b []byte) (int, error) {
	status, err := windows.WaitForSingleObject(windows.Handle(input.Fd()), 200)
	if err != nil {
		return 0, err
	}
	if status == uint32(windows.WAIT_TIMEOUT) {
		return 0, io.EOF
	}
	return input.Read(b)
}
