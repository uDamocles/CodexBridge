//go:build !darwin && !linux

package main

import (
	"errors"
	"os/exec"
)

func sleepInhibitionSupported() bool {
	return false
}

func newSleepInhibitionCommand() (*exec.Cmd, error) {
	return nil, errors.New("l’inhibition de veille nécessite macOS ou Linux")
}

func stopSleepInhibitionCommand(command *exec.Cmd) error {
	return nil
}
