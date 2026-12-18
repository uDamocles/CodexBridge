//go:build linux

package main

import (
	"errors"
	"fmt"
	"os/exec"
	"syscall"
)

func sleepInhibitionSupported() bool {
	return true
}

func newSleepInhibitionCommand() (*exec.Cmd, error) {
	path, err := exec.LookPath("systemd-inhibit")
	if err != nil {
		return nil, fmt.Errorf("systemd-inhibit est introuvable : %w", err)
	}
	command := exec.Command(
		path,
		"--what=idle:sleep",
		"--who=Codex Bridge",
		"--why=Le backend Codex Bridge est actif",
		"--mode=block",
		"/bin/sleep",
		"infinity",
	)
	command.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	return command, nil
}

func stopSleepInhibitionCommand(command *exec.Cmd) error {
	if command.Process == nil {
		return nil
	}
	err := syscall.Kill(-command.Process.Pid, syscall.SIGTERM)
	if errors.Is(err, syscall.ESRCH) {
		return nil
	}
	return err
}
