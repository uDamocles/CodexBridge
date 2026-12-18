package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestPushDeviceStorePersistsPrivateAndroidTokens(t *testing.T) {
	path := filepath.Join(t.TempDir(), pushDevicesFile)
	store := newPushDeviceStore(path)
	token := strings.Repeat("firebase-device-token-", 3)
	deviceID := strings.Repeat("wireguard-public-key-", 2)
	if err := store.Register(token, "android", deviceID); err != nil {
		t.Fatal(err)
	}
	tokens, err := newPushDeviceStore(path).Tokens()
	if err != nil {
		t.Fatal(err)
	}
	if len(tokens) != 1 || tokens[0] != token {
		t.Fatalf("unexpected persisted tokens: %#v", tokens)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0600 {
		t.Fatalf("push token file permissions are %o", info.Mode().Perm())
	}
	secondToken := strings.Repeat("second-firebase-token-", 3)
	if err := store.Register(secondToken, "android", strings.Repeat("other-wireguard-key-", 2)); err != nil {
		t.Fatal(err)
	}
	if err := store.RemoveDevice(deviceID); err != nil {
		t.Fatal(err)
	}
	tokens, err = store.Tokens()
	if err != nil || len(tokens) != 1 || tokens[0] != secondToken {
		t.Fatalf("device revocation removed the wrong tokens: %#v, %v", tokens, err)
	}
	if err := store.Remove(token); err != nil {
		t.Fatal(err)
	}
	if err := store.Remove(secondToken); err != nil {
		t.Fatal(err)
	}
	tokens, err = store.Tokens()
	if err != nil || len(tokens) != 0 {
		t.Fatalf("push tokens were not removed: %#v, %v", tokens, err)
	}
}

func TestBrokerRegistersAndRevokesPushTokenWithSignedRequests(t *testing.T) {
	temporary := t.TempDir()
	sleep := newTestSleepManager(filepath.Join(temporary, "settings.json"))
	defer sleep.Close()
	token := strings.Repeat("p", 32)
	server := newBrokerServer(token, sleep)
	server.configurePush(newPushManager(filepath.Join(temporary, pushDevicesFile), "", sleep.PhoneNotificationsEnabled))
	deviceToken := strings.Repeat("firebase-device-token-", 3)
	body, _ := json.Marshal(pushDeviceRegistration{
		Token: deviceToken, Platform: "android", DeviceID: strings.Repeat("wireguard-public-key-", 2),
	})

	register := makeSignedRequestForPath(token, "push-register-nonce", "/api/v2/push/devices", body)
	registerRecorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(registerRecorder, register)
	if registerRecorder.Code != http.StatusOK {
		t.Fatalf("unexpected registration status %d: %s", registerRecorder.Code, registerRecorder.Body.String())
	}
	registered, err := server.push.store.Tokens()
	if err != nil || len(registered) != 1 || registered[0] != deviceToken {
		t.Fatalf("push token was not registered: %#v, %v", registered, err)
	}

	revoke := makeSignedRequestForPath(token, "push-revoke-nonce", "/api/v2/push/devices/remove", body)
	revokeRecorder := httptest.NewRecorder()
	server.externalHandler().ServeHTTP(revokeRecorder, revoke)
	if revokeRecorder.Code != http.StatusOK {
		t.Fatalf("unexpected revocation status %d: %s", revokeRecorder.Code, revokeRecorder.Body.String())
	}
	registered, err = server.push.store.Tokens()
	if err != nil || len(registered) != 0 {
		t.Fatalf("push token was not revoked: %#v, %v", registered, err)
	}

	var status pushStatus
	if err := json.NewDecoder(bytes.NewReader(revokeRecorder.Body.Bytes())).Decode(&status); err != nil {
		t.Fatal(err)
	}
	if status.Devices != 0 {
		t.Fatalf("unexpected push status after revocation: %+v", status)
	}
}

func TestPushMessagesKeepOnlyActionableEventsAndCurrentPlanStep(t *testing.T) {
	session := &brokerSession{
		id:          "session-one",
		cfg:         config{ProjectID: "bridge", ProjectName: "Codex Bridge"},
		displayName: "Migration Ubuntu",
	}
	reasoning := pushMessagesForEvent(session, bridgeEvent{
		SessionID: "session-one",
		Kind:      "activity",
		Method:    "item/reasoning/summaryTextDelta",
		Text:      "private reasoning",
	})
	if len(reasoning) != 0 {
		t.Fatalf("reasoning must never produce a push: %#v", reasoning)
	}

	planData, _ := json.Marshal(map[string]any{"plan": []any{
		map[string]any{"step": "Étape terminée", "status": "completed"},
		map[string]any{"step": "Configurer Firebase", "status": "inProgress"},
		map[string]any{"step": "Tester", "status": "pending"},
	}})
	plan := pushMessagesForEvent(session, bridgeEvent{
		SessionID: "session-one",
		Kind:      "event",
		Method:    "turn/plan/updated",
		Data:      planData,
	})
	if len(plan) != 1 || plan[0].Data["type"] != "plan_step_changed" ||
		plan[0].Data["body"] != "Étape 2/3 · Configurer Firebase" {
		t.Fatalf("unexpected plan push: %#v", plan)
	}
	for _, value := range plan[0].Data {
		if strings.Contains(value, "private reasoning") {
			t.Fatal("plan push leaked reasoning")
		}
	}
	completedPlanData, _ := json.Marshal(map[string]any{"plan": []any{
		map[string]any{"step": "Étape terminée", "status": "completed"},
	}})
	completedPlan := pushMessagesForEvent(session, bridgeEvent{
		SessionID: "session-one",
		Kind:      "event",
		Method:    "turn/plan/updated",
		Data:      completedPlanData,
	})
	if len(completedPlan) != 1 || completedPlan[0].Data["action"] != "cancel" {
		t.Fatalf("completed plan must cancel its notification: %#v", completedPlan)
	}
}

func TestPushMessagesCoverApprovalCompletionAndCancellation(t *testing.T) {
	session := &brokerSession{
		id:  "session-one",
		cfg: config{ProjectID: "bridge", ProjectName: "Codex Bridge"},
	}
	pending := approval{
		ID:        "approval-one",
		Method:    "item/commandExecution/requestApproval",
		Command:   "secret command",
		CreatedAt: time.Now().UTC(),
	}
	data, _ := json.Marshal(pending)
	approvalMessages := pushMessagesForEvent(session, bridgeEvent{
		SessionID: "session-one", Kind: "approval", Data: data,
	})
	if len(approvalMessages) != 1 || approvalMessages[0].Priority != "HIGH" {
		t.Fatalf("unexpected approval push: %#v", approvalMessages)
	}
	for _, value := range approvalMessages[0].Data {
		if strings.Contains(value, pending.Command) {
			t.Fatal("approval push leaked the command")
		}
	}
	resolved := pushMessagesForEvent(session, bridgeEvent{
		SessionID: "session-one", Kind: "approval_resolved", Text: pending.ID,
	})
	if len(resolved) != 1 || resolved[0].Data["action"] != "cancel" ||
		resolved[0].Data["notificationId"] != approvalMessages[0].Data["notificationId"] {
		t.Fatalf("approval cancellation does not target its notification: %#v", resolved)
	}
	completed := pushMessagesForEvent(session, bridgeEvent{
		SessionID: "session-one", Kind: "turn_completed",
	})
	if len(completed) != 1 || completed[0].Data["type"] != "turn_completed" {
		t.Fatalf("unexpected completion push: %#v", completed)
	}
}

func TestMutedPhoneAlertsKeepEilikAndCancellationMessages(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	server := newBrokerServer(strings.Repeat("n", 32), manager)
	server.push.credentials = &firebaseCredentials{}
	server.eilik = &eilikNotifier{queue: make(chan eilikNotice, 8), seen: make(map[string]time.Time), approvalPending: func(string, string) bool { return true }}
	if _, err := server.registry.register(sessionRegistration{SessionID: "muted", ProjectDirectory: t.TempDir(), Source: "console"}); err != nil {
		t.Fatal(err)
	}
	if _, err := manager.SetPhoneNotifications(false); err != nil {
		t.Fatal(err)
	}
	for _, event := range []bridgeEvent{
		{Kind: "turn_completed", SessionID: "muted", Data: json.RawMessage(`{"turn":{"id":"t","status":"completed"}}`)},
		{Kind: "approval", SessionID: "muted", Data: json.RawMessage(`{"id":"a","method":"item/permissions/requestApproval"}`)},
	} {
		server.handlePublishedEvent("muted", event)
	}
	if len(server.push.queue) != 0 {
		t.Fatal("muted alerts entered the phone queue")
	}
	for _, action := range []string{"done", "question"} {
		select {
		case notice := <-server.eilik.queue:
			if notice.Action != action {
				t.Fatalf("unexpected robot action: %+v", notice)
			}
		default:
			t.Fatalf("robot action %s was muted", action)
		}
	}
	server.handlePublishedEvent("muted", bridgeEvent{Kind: "approval_resolved", SessionID: "muted", Text: "a"})
	if len(server.push.queue) != 1 {
		t.Fatal("resolved phone alerts must still be cancelled")
	}
	<-server.push.queue
	// A queued alert is dropped before any network call when the setting changes.
	if err := server.push.send("unused-token", pushMessage{Data: map[string]string{"action": "show"}}); err != nil {
		t.Fatalf("muted queued alert attempted to send: %v", err)
	}
	if _, err := manager.SetPhoneNotifications(true); err != nil {
		t.Fatal(err)
	}
	server.handlePublishedEvent("muted", bridgeEvent{Kind: "turn_completed", SessionID: "muted"})
	if len(server.push.queue) != 1 {
		t.Fatal("phone notifications did not resume")
	}
}
