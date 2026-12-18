package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

func TestBrokerAcceptsSignedRestartRequest(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("r", 32)
	server := newBrokerServer(token, manager)
	restarted := false
	server.restart = func() error {
		restarted = true
		return nil
	}

	body := []byte(`{}`)
	request := makeSignedRequestForPath(
		token,
		"restart-backend-nonce",
		"/api/v2/restart",
		body,
	)
	recorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusAccepted {
		t.Fatalf("unexpected status %d: %s", recorder.Code, recorder.Body.String())
	}
	if !restarted {
		t.Fatal("restart callback was not invoked")
	}
	var response map[string]any
	if err := json.NewDecoder(recorder.Body).Decode(&response); err != nil {
		t.Fatal(err)
	}
	if response["accepted"] != true || response["previousInstanceId"] != server.instanceID {
		t.Fatalf("unexpected restart response: %#v", response)
	}
}

func TestBrokerSnapshotContainsInstanceIdentifier(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("i", 32)
	server := newBrokerServer(token, manager)

	request := httptest.NewRequest(http.MethodGet, "/api/v2/snapshot", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	recorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(recorder, request)
	var snapshot brokerSnapshot
	if err := json.NewDecoder(recorder.Body).Decode(&snapshot); err != nil {
		t.Fatal(err)
	}
	if snapshot.InstanceID == "" || snapshot.InstanceID != server.instanceID {
		t.Fatalf("unexpected broker instance id: %q", snapshot.InstanceID)
	}
}

func TestBrokerReloadsTunnelWithoutLosingSessionsOrInstance(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("t", 32)
	server := newBrokerServer(token, manager)
	reloaded := false
	server.reloadTunnel = func() error {
		reloaded = true
		return nil
	}
	_, err := server.registry.register(sessionRegistration{
		SessionID:        "session-preserved",
		ProjectDirectory: "/tmp/project",
		CallbackURL:      "http://127.0.0.1:12345",
		CallbackSecret:   strings.Repeat("c", 32),
		Connected:        true,
	})
	if err != nil {
		t.Fatal(err)
	}
	instanceID := server.instanceID

	request := httptest.NewRequest(http.MethodPost, "/internal/v1/tunnel/reload", nil)
	request.RemoteAddr = "127.0.0.1:12345"
	request.Header.Set("Authorization", "Bearer "+token)
	recorder := httptest.NewRecorder()
	server.internalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("unexpected tunnel reload status %d: %s", recorder.Code, recorder.Body.String())
	}
	if !reloaded {
		t.Fatal("tunnel reload callback was not invoked")
	}
	snapshot := server.registry.snapshot(0)
	if server.instanceID != instanceID || len(snapshot.Sessions) != 1 || snapshot.Sessions[0].SessionID != "session-preserved" {
		t.Fatalf("broker state changed during tunnel reload: instance=%q snapshot=%+v", server.instanceID, snapshot)
	}
}
