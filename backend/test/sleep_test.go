package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestSleepManagerDefaultsToEnabledAndPersistsToggle(t *testing.T) {
	settingsPath := filepath.Join(t.TempDir(), "settings.json")
	manager := newTestSleepManager(settingsPath)
	if status := manager.Status(); !status.PreventSleep || !status.Active || !status.Supported {
		t.Fatalf("unexpected initial status: %+v", status)
	}

	status, err := manager.SetEnabled(false)
	if err != nil {
		t.Fatalf("disable sleep inhibition: %v", err)
	}
	if status.PreventSleep || status.Active {
		t.Fatalf("sleep inhibition remained enabled: %+v", status)
	}
	status, err = manager.SetSilentMode(true)
	if err != nil {
		t.Fatalf("enable silent mode: %v", err)
	}
	if !status.SilentMode {
		t.Fatalf("silent mode remained disabled: %+v", status)
	}
	manager.Close()

	restored := newTestSleepManager(settingsPath)
	defer restored.Close()
	if status := restored.Status(); status.PreventSleep || status.Active || !status.SilentMode {
		t.Fatalf("persisted preference was not restored: %+v", status)
	}
}

func TestBrokerUpdatesSilentModeWithSignedRequest(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("m", 32)
	server := newBrokerServer(token, manager)

	body := []byte(`{"enabled":true}`)
	request := makeSignedRequestForPath(
		token,
		"silent-setting-nonce",
		"/api/v2/settings/silent",
		body,
	)
	recorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("unexpected status %d: %s", recorder.Code, recorder.Body.String())
	}
	var status sleepInhibitionStatus
	if err := json.NewDecoder(bytes.NewReader(recorder.Body.Bytes())).Decode(&status); err != nil {
		t.Fatal(err)
	}
	if !status.SilentMode || !status.PreventSleep {
		t.Fatalf("unexpected response: %+v", status)
	}
}

func TestBrokerUpdatesSleepInhibitionWithSignedRequest(t *testing.T) {
	settingsPath := filepath.Join(t.TempDir(), "settings.json")
	if err := saveSleepPreferences(settingsPath, false); err != nil {
		t.Fatal(err)
	}
	manager := newTestSleepManager(settingsPath)
	defer manager.Close()
	token := strings.Repeat("s", 32)
	server := newBrokerServer(token, manager)

	body := []byte(`{"enabled":true}`)
	request := makeSignedRequestForPath(
		token,
		"sleep-setting-nonce",
		"/api/v2/settings/sleep",
		body,
	)
	recorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("unexpected status %d: %s", recorder.Code, recorder.Body.String())
	}
	var status sleepInhibitionStatus
	if err := json.NewDecoder(bytes.NewReader(recorder.Body.Bytes())).Decode(&status); err != nil {
		t.Fatal(err)
	}
	if !status.PreventSleep || !status.Active || !status.Supported {
		t.Fatalf("unexpected response: %+v", status)
	}

	snapshotRequest := httptest.NewRequest(http.MethodGet, "/api/v2/snapshot", nil)
	snapshotRequest.Header.Set("Authorization", "Bearer "+token)
	snapshotRecorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(snapshotRecorder, snapshotRequest)
	var snapshot brokerSnapshot
	if err := json.NewDecoder(snapshotRecorder.Body).Decode(&snapshot); err != nil {
		t.Fatal(err)
	}
	if !snapshot.Settings.PreventSleep || !snapshot.Settings.Active {
		t.Fatalf("snapshot does not contain active sleep settings: %+v", snapshot.Settings)
	}
}

func TestSleepManagerRestartsAnUnexpectedlyStoppedInhibitor(t *testing.T) {
	var starts atomic.Int32
	manager := newSleepManagerWithCommands(
		filepath.Join(t.TempDir(), "settings.json"),
		true,
		func() (*exec.Cmd, error) {
			if starts.Add(1) == 1 {
				return exec.Command("sh", "-c", "exit 1"), nil
			}
			return exec.Command("sleep", "30"), nil
		},
		func(command *exec.Cmd) error { return command.Process.Kill() },
	)
	defer manager.Close()

	deadline := time.Now().Add(3 * time.Second)
	for starts.Load() < 2 && time.Now().Before(deadline) {
		time.Sleep(25 * time.Millisecond)
	}
	if starts.Load() < 2 {
		t.Fatal("sleep inhibitor was not restarted after exiting")
	}
	if status := manager.Status(); !status.Active {
		t.Fatalf("restarted inhibitor should be active: %+v", status)
	}
}

func newTestSleepManager(settingsPath string) *sleepManager {
	return newSleepManagerWithCommands(
		settingsPath,
		true,
		func() (*exec.Cmd, error) { return exec.Command("sleep", "30"), nil },
		func(command *exec.Cmd) error { return command.Process.Kill() },
	)
}

func TestPhoneNotificationsDefaultAndPersistIndependently(t *testing.T) {
	for _, legacy := range []bool{false, true} {
		path := filepath.Join(t.TempDir(), "settings.json")
		if legacy {
			if err := os.WriteFile(path, []byte(`{"preventSleep":true,"silentMode":true}`), 0600); err != nil {
				t.Fatal(err)
			}
		}
		manager := newTestSleepManager(path)
		if !manager.PhoneNotificationsEnabled() {
			t.Fatal("notifications must default to enabled")
		}
		if _, err := manager.SetPhoneNotifications(false); err != nil {
			t.Fatal(err)
		}
		if _, err := manager.SetSilentMode(true); err != nil {
			t.Fatal(err)
		}
		if _, err := manager.SetEnabled(false); err != nil {
			t.Fatal(err)
		}
		manager.Close()
		restored := newTestSleepManager(path)
		if status := restored.Status(); status.PhoneNotifications || !status.SilentMode || status.PreventSleep {
			t.Fatalf("preferences were not preserved independently: %+v", status)
		}
		if status, err := restored.SetPhoneNotifications(true); err != nil || !status.PhoneNotifications || !status.SilentMode || status.PreventSleep {
			t.Fatalf("reenabling notifications changed other settings: %+v, %v", status, err)
		}
		restored.Close()
	}
}

func TestBrokerPhoneNotificationsSettingsEndpoints(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("n", 32)
	server := newBrokerServer(token, manager)
	for _, internal := range []bool{false, true} {
		path := "/api/v2/settings/notifications"
		handler := server.externalHandler()
		if internal {
			path = "/internal/v1/settings/notifications"
			handler = server.internalHandler()
		}
		for i, body := range []string{`{"enabled":false}`, `{"enabled":true}`, `{}`, `{"enabled":"false"}`, `{"enabled":null}`} {
			request := makeSignedRequestForPath(token, fmt.Sprintf("notifications-%t-%d", internal, i), path, []byte(body))
			request.RemoteAddr = "127.0.0.1:12345"
			recorder := httptest.NewRecorder()
			handler.ServeHTTP(recorder, request)
			want := http.StatusOK
			if i > 1 {
				want = http.StatusBadRequest
			}
			if recorder.Code != want {
				t.Fatalf("%s %s: status %d, want %d", path, body, recorder.Code, want)
			}
			if i <= 1 {
				var status sleepInhibitionStatus
				if err := json.Unmarshal(recorder.Body.Bytes(), &status); err != nil {
					t.Fatal(err)
				}
				events := server.registry.snapshot(0).Events
				if len(events) == 0 {
					t.Fatal("missing live notification setting")
				}
				event := events[len(events)-1]
				if event.SessionID != "" || event.Kind != "notification_settings" || decodeObject(event.Data)["phoneNotifications"] != status.PhoneNotifications {
					t.Fatal("incorrect notification setting broadcast")
				}
				if status.PhoneNotifications != (i == 1) || !status.PreventSleep {
					t.Fatalf("unexpected settings: %+v", status)
				}
			}
		}
		request := httptest.NewRequest(http.MethodPost, path, strings.NewReader(`{"enabled":false}`))
		request.RemoteAddr = "127.0.0.1:12345"
		recorder := httptest.NewRecorder()
		handler.ServeHTTP(recorder, request)
		if recorder.Code != http.StatusUnauthorized || !manager.PhoneNotificationsEnabled() {
			t.Fatal("unauthenticated request changed notifications")
		}
	}
}
