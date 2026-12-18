//go:build darwin

package main

import (
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"syscall"
)

func sleepInhibitionSupported() bool {
	return true
}

func newSleepInhibitionCommand() (*exec.Cmd, error) {
	path, err := exec.LookPath("caffeinate")
	if err != nil {
		return nil, fmt.Errorf("caffeinate est introuvable : %w", err)
	}
	return exec.Command(
		path,
		"-i",
		"-s",
		"-w",
		strconv.Itoa(os.Getpid()),
	), nil
}

func stopSleepInhibitionCommand(command *exec.Cmd) error {
	return command.Process.Signal(syscall.SIGTERM)
}
