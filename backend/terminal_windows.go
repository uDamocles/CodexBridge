package main

import (
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"os"
	"sync"
	"unsafe"

	"golang.org/x/sys/windows"
)

// ConPTY expects the HPCON itself as lpValue, not a pointer to a Go object.
var updateTerminalAttribute = windows.NewLazySystemDLL("kernel32.dll").NewProc("UpdateProcThreadAttribute")

func launchTUI(binary, directory string, args []string, pc windows.Handle) (windows.Handle, error) {
	exe, err := windows.UTF16PtrFromString(binary)
	if err != nil {
		return 0, err
	}
	line, err := windows.UTF16PtrFromString(windows.ComposeCommandLine(append([]string{binary}, args...)))
	if err != nil {
		return 0, err
	}
	cwd, err := windows.UTF16PtrFromString(directory)
	if err != nil {
		return 0, err
	}
	attrs, err := windows.NewProcThreadAttributeList(1)
	if err != nil {
		return 0, err
	}
	defer attrs.Delete()
	ok, _, callErr := updateTerminalAttribute.Call(uintptr(unsafe.Pointer(attrs.List())), 0, windows.PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, uintptr(pc), unsafe.Sizeof(pc), 0, 0)
	if ok == 0 {
		return 0, fmt.Errorf("ConPTY startup attribute: %w", callErr)
	}
	si := windows.StartupInfoEx{ProcThreadAttributeList: attrs.List()}
	si.Cb = uint32(unsafe.Sizeof(si))
	var pi windows.ProcessInformation
	if err := windows.CreateProcess(exe, line, nil, nil, false, windows.EXTENDED_STARTUPINFO_PRESENT, nil, cwd, &si.StartupInfo, &pi); err != nil {
		return 0, err
	}
	windows.CloseHandle(pi.Thread)
	return pi.Process, nil
}

func (t *codexTerminal) launch(binary, threadID, directory string, cols, rows int) error {
	remote := "unix://"
	if path := os.Getenv("CODEX_BRIDGE_CONSOLE_SOCKET"); path != "" {
		remote += path
	}
	return t.launchConPTY(binary, directory, []string{"resume", "--remote", remote, "--", threadID}, cols, rows)
}

func (t *codexTerminal) launchConPTY(binary, directory string, args []string, cols, rows int) error {
	if err := windows.NewLazySystemDLL("kernel32.dll").NewProc("CreatePseudoConsole").Find(); err != nil {
		return errors.New("ConPTY requires Windows 10 version 1809 or later")
	}
	inR, inW, err := os.Pipe()
	if err != nil {
		return err
	}
	defer inR.Close()
	outR, outW, err := os.Pipe()
	if err != nil {
		inW.Close()
		return err
	}
	defer outW.Close()
	var pc windows.Handle
	size := windows.Coord{X: int16(cols), Y: int16(rows)}
	if err = windows.CreatePseudoConsole(size, windows.Handle(inR.Fd()), windows.Handle(outW.Fd()), 0, &pc); err != nil {
		outR.Close()
		inW.Close()
		return err
	}
	process, err := launchTUI(binary, directory, args, pc)
	if err != nil {
		outR.Close()
		inW.Close()
		windows.ClosePseudoConsole(pc)
		return err
	}
	// Keep draining output while ClosePseudoConsole releases the console. Closing
	// the terminal never signals the shared Codex daemon or another conversation.
	var once sync.Once
	stopped := make(chan struct{})
	pending := make(chan []byte, 16)
	t.closeInput = func() {
		once.Do(func() {
			close(stopped)
			go func() { windows.ClosePseudoConsole(pc); inW.Close() }()
		})
	}
	t.sendInput = func(v any) error {
		input, ok := v.(map[string]any)
		if !ok {
			return errors.New("invalid terminal input")
		}
		if width, ok := input["cols"].(int); ok {
			height, _ := input["rows"].(int)
			if !terminalDimensions(width, height) {
				return errors.New("invalid terminal dimensions")
			}
			if err := windows.ResizePseudoConsole(pc, windows.Coord{X: int16(width), Y: int16(height)}); err != nil {
				return err
			}
		}
		if data, ok := input["data"].(string); ok {
			b, err := base64.StdEncoding.DecodeString(data)
			if err != nil || len(b) > 16*1024 {
				return errors.New("invalid terminal data")
			}
			select {
			case pending <- b:
			default:
				return errors.New("terminal input queue full")
			}
		}
		return nil
	}
	go func() {
		for {
			select {
			case <-stopped:
				return
			case b := <-pending:
				if _, err := inW.Write(b); err != nil {
					return
				}
			}
		}
	}()
	drained := make(chan struct{})
	go func() {
		defer close(drained)
		defer outR.Close()
		buf := make([]byte, 16384)
		for {
			n, err := outR.Read(buf)
			if n > 0 {
				t.publish(terminalFrame{Data: base64.StdEncoding.EncodeToString(buf[:n])})
			}
			if err != nil {
				if err != io.EOF {
					t.close()
				}
				return
			}
		}
	}()
	go func() {
		defer close(t.done)
		defer windows.CloseHandle(process)
		windows.WaitForSingleObject(process, windows.INFINITE)
		var status uint32 = 1
		windows.GetExitCodeProcess(process, &status)
		t.close()
		<-drained
		code := int(status)
		t.publish(terminalFrame{Exit: &code})
	}()
	return nil
}
