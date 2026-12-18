package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type rpcResult struct {
	Result json.RawMessage
	Error  json.RawMessage
}

type proxy struct {
	hub                *hub
	childIn            io.WriteCloser
	writeMu            sync.Mutex
	nextID             atomic.Int64
	pendingMu          sync.Mutex
	pending            map[string]chan rpcResult
	observedRequestsMu sync.Mutex
	observedRequests   map[string]string
	onProjectDirectory func(string)
	onServerMessage    func(rpcEnvelope)
}

func newProxy(h *hub, projectCallbacks ...func(string)) *proxy {
	p := &proxy{
		hub:              h,
		pending:          make(map[string]chan rpcResult),
		observedRequests: make(map[string]string),
	}
	if len(projectCallbacks) > 0 {
		p.onProjectDirectory = projectCallbacks[0]
	}
	p.nextID.Store(-1)
	return p
}

func (p *proxy) run(ctx context.Context, binary string, args []string) error {
	command := exec.CommandContext(ctx, binary, args...)
	command.Env = append(os.Environ(), "CODEX_BRIDGE_PROXY_ACTIVE=1")
	childIn, err := command.StdinPipe()
	if err != nil {
		return fmt.Errorf("open Codex stdin: %w", err)
	}
	childOut, err := command.StdoutPipe()
	if err != nil {
		return fmt.Errorf("open Codex stdout: %w", err)
	}
	command.Stderr = os.Stderr
	p.childIn = childIn
	if err := command.Start(); err != nil {
		return fmt.Errorf("start Codex: %w", err)
	}
	p.hub.setConnected(true)

	outputDone := make(chan error, 1)
	inputDone := make(chan error, 1)
	go func() { outputDone <- p.forwardServerOutput(childOut, os.Stdout) }()
	go func() { inputDone <- p.forwardClientInput(os.Stdin) }()

	waitErr := command.Wait()
	p.hub.setConnected(false)
	select {
	case err := <-outputDone:
		if err != nil && !errors.Is(err, io.EOF) {
			return err
		}
	default:
	}
	select {
	case err := <-inputDone:
		if err != nil && !errors.Is(err, io.EOF) {
			return err
		}
	default:
	}
	if waitErr != nil {
		return fmt.Errorf("Codex exited: %w", waitErr)
	}
	return nil
}

func (p *proxy) forwardServerOutput(source io.Reader, destination io.Writer) error {
	scanner := newScanner(source)
	for scanner.Scan() {
		line := append([]byte(nil), scanner.Bytes()...)
		var envelope rpcEnvelope
		if json.Unmarshal(line, &envelope) == nil {
			if len(envelope.ID) > 0 && envelope.Method == "" && p.resolveInjected(envelope) {
				continue
			}
			if envelope.Method == "" && len(envelope.ID) > 0 {
				p.observeServerResponse(envelope)
			}
			if envelope.Method != "" {
				p.observeServerNotification(envelope)
				p.hub.recordServerMessage(envelope)
				if p.onServerMessage != nil {
					p.onServerMessage(envelope)
				}
			}
		}
		if _, err := destination.Write(append(line, '\n')); err != nil {
			return fmt.Errorf("write client output: %w", err)
		}
	}
	return scanner.Err()
}

func (p *proxy) forwardClientInput(source io.Reader) error {
	scanner := newScanner(source)
	for scanner.Scan() {
		line := append([]byte(nil), scanner.Bytes()...)
		var envelope rpcEnvelope
		if json.Unmarshal(line, &envelope) == nil {
			if envelope.Method != "" {
				p.observeClientRequest(envelope)
			}
			if envelope.Method == "" && len(envelope.ID) > 0 {
				if p.hub.shouldDropClientResponse(envelope.ID) {
					continue
				}
				if resolved, ok := p.hub.recordClientResponse(envelope); ok && p.onServerMessage != nil {
					p.onServerMessage(resolved)
				}
			}
		}
		if err := p.writeLine(line); err != nil {
			return err
		}
	}
	return scanner.Err()
}

func (p *proxy) observeClientRequest(envelope rpcEnvelope) {
	if len(envelope.ID) > 0 {
		p.observedRequestsMu.Lock()
		p.observedRequests[rawKeyFromJSON(envelope.ID)] = envelope.Method
		p.observedRequestsMu.Unlock()
	}
	if envelope.Method == "thread/start" {
		p.reportProjectDirectory(stringValue(decodeObject(envelope.Params), "cwd"))
	}
}

func (p *proxy) observeServerResponse(envelope rpcEnvelope) {
	key := rawKeyFromJSON(envelope.ID)
	p.observedRequestsMu.Lock()
	method := p.observedRequests[key]
	delete(p.observedRequests, key)
	p.observedRequestsMu.Unlock()
	if method != "thread/start" && method != "thread/resume" && method != "thread/read" {
		return
	}
	p.reportProjectDirectory(threadDirectory(envelope.Result))
	if p.hub != nil {
		object := decodeObject(envelope.Result)
		thread, _ := object["thread"].(map[string]any)
		model, effort := stringValue(thread, "model"), stringValue(thread, "reasoningEffort")
		if model == "" {
			model, effort = stringValue(object, "model"), stringValue(object, "reasoningEffort")
		}
		p.hub.setModel(model, effort)
	}
}

func (p *proxy) observeServerNotification(envelope rpcEnvelope) {
	if envelope.Method != "thread/started" {
		return
	}
	p.reportProjectDirectory(threadDirectory(envelope.Params))
}

func (p *proxy) reportProjectDirectory(directory string) {
	directory = strings.TrimSpace(directory)
	if directory != "" && p.onProjectDirectory != nil {
		p.onProjectDirectory(directory)
	}
}

func threadDirectory(raw json.RawMessage) string {
	object := decodeObject(raw)
	if directory := stringValue(object, "cwd"); directory != "" {
		return directory
	}
	thread, _ := object["thread"].(map[string]any)
	return stringValue(thread, "cwd")
}

func (p *proxy) writeLine(line []byte) error {
	p.writeMu.Lock()
	defer p.writeMu.Unlock()
	if p.childIn == nil {
		return errors.New("Codex app-server is not connected")
	}
	if _, err := p.childIn.Write(append(line, '\n')); err != nil {
		return fmt.Errorf("write Codex input: %w", err)
	}
	return nil
}

func (p *proxy) respondToApproval(pending approval, result any) error {
	line, err := json.Marshal(map[string]any{"id": pending.RPCID, "result": result})
	if err != nil {
		return err
	}
	if err := p.writeLine(line); err != nil {
		return err
	}
	p.hub.publish(approvalResolvedEvent(pending, mustJSON(result)))
	return nil
}

func (p *proxy) call(ctx context.Context, method string, params any) (json.RawMessage, error) {
	id := p.nextID.Add(-1)
	idRaw := json.RawMessage(fmt.Sprintf("%d", id))
	key := rawKeyFromJSON(idRaw)
	response := make(chan rpcResult, 1)
	p.pendingMu.Lock()
	p.pending[key] = response
	p.pendingMu.Unlock()

	line, err := json.Marshal(map[string]any{"id": id, "method": method, "params": params})
	if err != nil {
		p.removePending(key)
		return nil, err
	}
	if err := p.writeLine(line); err != nil {
		p.removePending(key)
		return nil, err
	}

	select {
	case result := <-response:
		if len(result.Error) > 0 && string(result.Error) != "null" {
			return nil, fmt.Errorf("Codex RPC %s failed: %s", method, result.Error)
		}
		return result.Result, nil
	case <-ctx.Done():
		p.removePending(key)
		return nil, ctx.Err()
	case <-time.After(30 * time.Second):
		p.removePending(key)
		return nil, fmt.Errorf("Codex RPC %s timed out", method)
	}
}

func (p *proxy) resolveInjected(envelope rpcEnvelope) bool {
	key := rawKeyFromJSON(envelope.ID)
	p.pendingMu.Lock()
	response, ok := p.pending[key]
	if ok {
		delete(p.pending, key)
	}
	p.pendingMu.Unlock()
	if ok {
		response <- rpcResult{Result: envelope.Result, Error: envelope.Error}
		close(response)
	}
	return ok
}

func (p *proxy) removePending(key string) {
	p.pendingMu.Lock()
	delete(p.pending, key)
	p.pendingMu.Unlock()
}

func newScanner(reader io.Reader) *bufio.Scanner {
	scanner := bufio.NewScanner(reader)
	scanner.Buffer(make([]byte, 64*1024), 16*1024*1024)
	return scanner
}

func mustJSON(value any) json.RawMessage {
	encoded, _ := json.Marshal(value)
	return encoded
}
