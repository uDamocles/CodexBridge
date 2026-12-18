package main

import (
	"bytes"
	"encoding/json"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

func TestDashboardRendersBackendSessionsSettingsAndTunnel(t *testing.T) {
	now := time.Date(2026, 8, 28, 9, 30, 0, 0, time.Local)
	state := dashboardState{
		Now:    now,
		Online: true,
		Snapshot: brokerSnapshot{
			InstanceID: "4242-instance",
			Sessions: []sessionSummary{
				{
					SessionID:        "session-attention",
					ProjectName:      "CakePBX",
					DisplayName:      "Facturation",
					Connected:        true,
					PendingApprovals: 1,
					Approvals: []approval{{
						Method: "item/fileChange/requestApproval",
						FileChanges: []fileChange{{
							Path: "api/invoice.go",
						}},
					}},
					LastActivity: now.Add(-time.Minute),
				},
				{
					SessionID:      "session-running",
					ProjectName:    "Codex Bridge",
					Connected:      true,
					TurnInProgress: true,
					LastActivity:   now.Add(-5 * time.Second),
				},
			},
		},
		Preferences: sleepInhibitionStatus{
			PhoneNotifications: true,
			PreventSleep:       true,
			SilentMode:         true,
			Active:             true,
			Supported:          true,
		},
		Tunnel: &tunnelConfig{
			ListenPort: 51820,
			Peers:      []tunnelPeer{{Name: "Pixel"}, {Name: "Tablette"}},
		},
		Logs: []string{"broker listening", "conversation registered"},
	}
	state.Snapshot.Push = pushStatus{Enabled: true, Devices: 2}

	rendered := renderDashboard(state, 100, false, "Mode silencieux mis à jour.")
	for _, expected := range []string{
		"● ACTIF",
		"PID 4242",
		"2 appareil(s)",
		"Veille empêchée   oui",
		"Mode silencieux activé",
		"Notifications push Firebase actives  2 appareil(s) inscrit(s)",
		"CONVERSATIONS (2)",
		"ATTENTION",
		"Facturation",
		"Modification de api/invoice.go",
		"EN COURS",
		"Codex Bridge",
		"conversation registered",
		"[a] Ajouter un appareil",
		"[x] Arrêter",
	} {
		if !strings.Contains(rendered, expected) {
			t.Fatalf("dashboard does not contain %q:\n%s", expected, rendered)
		}
	}
	if !strings.Contains(rendered, "[q] Quitter\n\nActualisation automatique") {
		t.Fatalf("automatic refresh note is not separated from commands:\n%s", rendered)
	}
}

func TestDashboardPhoneAndSensitiveViewsKeepSecretsHiddenByDefault(t *testing.T) {
	const (
		privateKey  = "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE="
		sharedToken = "dashboard-test-shared-token-that-must-stay-hidden"
	)
	state := dashboardState{
		Now: time.Date(2026, 8, 28, 11, 0, 0, 0, time.Local),
		Tunnel: &tunnelConfig{
			PrivateKey: privateKey,
			Address:    "10.14.0.1/24",
			ListenPort: 51820,
			Endpoint:   "bridge.example.test:51820",
			Peers: []tunnelPeer{{
				Name:      "Pixel de test",
				PublicKey: "AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=",
				Address:   "10.14.0.2/32",
				CreatedAt: time.Date(2026, 8, 27, 8, 15, 0, 0, time.UTC),
			}},
		},
	}

	mainView := renderDashboardView(state, 100, false, "", dashboardMainView, sharedToken)
	phoneView := renderDashboardView(state, 100, false, "", dashboardPhonesView, sharedToken)
	for name, rendered := range map[string]string{"principal": mainView, "appareils": phoneView} {
		if strings.Contains(rendered, privateKey) || strings.Contains(rendered, sharedToken) {
			t.Fatalf("%s view leaked a secret:\n%s", name, rendered)
		}
	}
	for _, expected := range []string{
		"Pixel de test",
		"10.14.0.2/32",
		"bridge.example.test:51820",
		"stockée uniquement sur cet appareil",
		"Jeton partagé          masqué ici",
		"[x] Supprimer un appareil",
		"[e] Redétecter l’endpoint public",
	} {
		if !strings.Contains(phoneView, expected) {
			t.Fatalf("phone view does not contain %q:\n%s", expected, phoneView)
		}
	}

	sensitiveView := renderDashboardView(state, 100, false, "", dashboardTunnelSecretsView, sharedToken)
	for _, expected := range []string{privateKey, sharedToken, "[c] Cacher immédiatement"} {
		if !strings.Contains(sensitiveView, expected) {
			t.Fatalf("sensitive view does not contain %q:\n%s", expected, sensitiveView)
		}
	}
}

func TestDashboardExplainsWhetherSleepIsPrevented(t *testing.T) {
	if got := sleepPreventionStatus(sleepInhibitionStatus{PreventSleep: false, Supported: true}); got != "non (veille autorisée)" {
		t.Fatalf("unexpected disabled label: %q", got)
	}
	if got := sleepPreventionStatus(sleepInhibitionStatus{PreventSleep: true, Active: true, Supported: true}); got != "oui" {
		t.Fatalf("unexpected active label: %q", got)
	}
}

func TestDashboardCreatesCompleteOneTimePhoneEnrollment(t *testing.T) {
	configDirectory := t.TempDir()
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", configDirectory)
	const token = "test-shared-token-that-is-long-enough-for-enrollment"
	serverPrivateKey, err := wgtypes.GeneratePrivateKey()
	if err != nil {
		t.Fatal(err)
	}
	if err := saveTunnelConfig(tunnelConfig{
		PrivateKey: serverPrivateKey.String(),
		Address:    defaultTunnelAddress,
		ListenPort: defaultTunnelPort,
		Endpoint:   "bridge.example.test:51820",
		Peers:      []tunnelPeer{},
	}); err != nil {
		t.Fatal(err)
	}

	enrollment, bitmap, err := createPhoneEnrollment(
		"Pixel QR",
		token,
	)
	if err != nil {
		t.Fatal(err)
	}
	if enrollment.Kind != phoneEnrollmentKind || enrollment.Version != 2 {
		t.Fatalf("unexpected enrollment envelope: %+v", enrollment)
	}
	if enrollment.Name != "Pixel QR" ||
		enrollment.BaseURL != "http://10.14.0.1:8787" ||
		enrollment.Token != token ||
		enrollment.WireGuardAddress != "10.14.0.2/32" ||
		enrollment.WireGuardEndpoint != "bridge.example.test:51820" {
		t.Fatalf("incomplete enrollment: %+v", enrollment)
	}
	if enrollment.WireGuardPrivateKey == "" ||
		enrollment.WireGuardPublicKey == "" ||
		enrollment.WireGuardPeerPublicKey == "" {
		t.Fatalf("missing enrollment keys: %+v", enrollment)
	}
	if len(bitmap) < 21 || len(bitmap) != len(bitmap[0]) {
		t.Fatalf("unexpected QR bitmap size: %dx%d", len(bitmap), len(bitmap[0]))
	}
	if len(bitmap) > 65 {
		t.Fatalf("enrollment QR code is too wide for a normal terminal: %d modules", len(bitmap))
	}
	compactPayload, err := encodePhoneEnrollmentQR(enrollment)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(compactPayload, "CB2:") || strings.Contains(compactPayload, enrollment.Token) {
		t.Fatalf("enrollment was not encoded as a compact opaque payload: %q", compactPayload)
	}
	pngContent, err := phoneEnrollmentQRCodePNG(enrollment, 640)
	if err != nil {
		t.Fatal(err)
	}
	pngConfiguration, err := png.DecodeConfig(bytes.NewReader(pngContent))
	if err != nil {
		t.Fatal(err)
	}
	if pngConfiguration.Width != 640 || pngConfiguration.Height != 640 {
		t.Fatalf("enrollment preview is not square: %dx%d", pngConfiguration.Width, pngConfiguration.Height)
	}

	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Peers) != 1 || cfg.Peers[0].PublicKey != enrollment.WireGuardPublicKey {
		t.Fatalf("phone was not authorized: %+v", cfg.Peers)
	}
	encodedConfig, err := os.ReadFile(filepath.Join(configDirectory, tunnelConfigFile))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(encodedConfig), enrollment.WireGuardPrivateKey) ||
		strings.Contains(string(encodedConfig), token) {
		t.Fatal("the phone private key or shared token was persisted in wireguard.json")
	}

	var terminal strings.Builder
	renderTerminalQRCode(&terminal, bitmap)
	if !strings.Contains(terminal.String(), "\033[30;47m") ||
		!strings.ContainsAny(terminal.String(), "█▀▄") {
		t.Fatalf("QR code was not rendered for the terminal: %q", terminal.String())
	}

	var graphicalPreviewTerminal strings.Builder
	renderEnrollmentQRCode(&graphicalPreviewTerminal, bitmap, true)
	if graphicalPreviewTerminal.Len() != 0 {
		t.Fatalf("terminal QR remained visible despite graphical preview: %q", graphicalPreviewTerminal.String())
	}

	var fallbackTerminal strings.Builder
	renderEnrollmentQRCode(&fallbackTerminal, bitmap, false)
	if !strings.Contains(fallbackTerminal.String(), "\033[30;47m") {
		t.Fatalf("terminal QR fallback was not rendered: %q", fallbackTerminal.String())
	}
}

func TestDashboardAutomaticallyDetectsAndPersistsMissingEnrollmentEndpoint(t *testing.T) {
	configDirectory := t.TempDir()
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", configDirectory)
	t.Setenv("CODEX_BRIDGE_PUBLIC_IP_URL", "https://public-ip.test")
	previousHTTPClient := publicIPHTTPClient
	publicIPHTTPClient = &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.URL.String() != "https://public-ip.test" {
			t.Fatalf("unexpected public IP lookup URL: %s", request.URL)
		}
		return &http.Response{
			StatusCode: http.StatusOK,
			Body:       io.NopCloser(strings.NewReader("8.8.8.8\n")),
			Header:     make(http.Header),
		}, nil
	})}
	t.Cleanup(func() { publicIPHTTPClient = previousHTTPClient })
	serverPrivateKey, err := wgtypes.GeneratePrivateKey()
	if err != nil {
		t.Fatal(err)
	}
	if err := saveTunnelConfig(tunnelConfig{
		PrivateKey: serverPrivateKey.String(),
		Address:    defaultTunnelAddress,
		ListenPort: defaultTunnelPort,
		Peers:      []tunnelPeer{},
	}); err != nil {
		t.Fatal(err)
	}

	enrollment, _, err := createPhoneEnrollment(
		"Pixel automatique",
		"test-shared-token-that-is-long-enough-for-enrollment",
	)
	if err != nil {
		t.Fatal(err)
	}
	if enrollment.WireGuardEndpoint != "8.8.8.8:51820" {
		t.Fatalf("unexpected detected endpoint: %q", enrollment.WireGuardEndpoint)
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Endpoint != enrollment.WireGuardEndpoint {
		t.Fatalf("detected endpoint was not persisted: %q", cfg.Endpoint)
	}
}

func TestDashboardRejectsInvalidConfiguredEnrollmentEndpoint(t *testing.T) {
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", t.TempDir())
	t.Setenv("CODEX_BRIDGE_WIREGUARD_ENDPOINT", "endpoint-sans-port")
	_, _, err := createPhoneEnrollment(
		"Pixel QR",
		"test-shared-token-that-is-long-enough-for-enrollment",
	)
	if err == nil || !strings.Contains(err.Error(), "hôte:port") {
		t.Fatalf("unexpected endpoint error: %v", err)
	}
}

func TestDashboardInternalEndpointsExposeSnapshotAndUpdateSettings(t *testing.T) {
	settingsPath := filepath.Join(t.TempDir(), "settings.json")
	manager := newTestSleepManager(settingsPath)
	defer manager.Close()
	token := strings.Repeat("d", 32)
	server := newBrokerServer(token, manager)

	snapshotRequest := httptest.NewRequest(http.MethodGet, "/internal/v1/snapshot?since=0", nil)
	snapshotRequest.RemoteAddr = "127.0.0.1:12345"
	snapshotRequest.Header.Set("Authorization", "Bearer "+token)
	snapshotRecorder := httptest.NewRecorder()
	server.internalHandler().ServeHTTP(snapshotRecorder, snapshotRequest)
	if snapshotRecorder.Code != http.StatusOK {
		t.Fatalf("unexpected snapshot status %d: %s", snapshotRecorder.Code, snapshotRecorder.Body.String())
	}
	var snapshot brokerSnapshot
	if err := json.NewDecoder(snapshotRecorder.Body).Decode(&snapshot); err != nil {
		t.Fatal(err)
	}
	if snapshot.InstanceID != server.instanceID || !snapshot.Settings.PreventSleep {
		t.Fatalf("unexpected dashboard snapshot: %+v", snapshot)
	}

	settingRequest := httptest.NewRequest(
		http.MethodPost,
		"/internal/v1/settings/silent",
		strings.NewReader(`{"enabled":true}`),
	)
	settingRequest.RemoteAddr = "127.0.0.1:12345"
	settingRequest.Header.Set("Authorization", "Bearer "+token)
	settingRecorder := httptest.NewRecorder()
	server.internalHandler().ServeHTTP(settingRecorder, settingRequest)
	if settingRecorder.Code != http.StatusOK {
		t.Fatalf("unexpected settings status %d: %s", settingRecorder.Code, settingRecorder.Body.String())
	}
	if status := manager.Status(); !status.SilentMode {
		t.Fatalf("silent mode was not enabled: %+v", status)
	}
}

func TestDashboardInternalEndpointsRejectRemoteClients(t *testing.T) {
	manager := newTestSleepManager(filepath.Join(t.TempDir(), "settings.json"))
	defer manager.Close()
	token := strings.Repeat("e", 32)
	server := newBrokerServer(token, manager)

	request := httptest.NewRequest(http.MethodGet, "/internal/v1/snapshot", nil)
	request.RemoteAddr = "192.0.2.10:12345"
	request.Header.Set("Authorization", "Bearer "+token)
	recorder := httptest.NewRecorder()
	server.internalHandler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusUnauthorized {
		t.Fatalf("unexpected remote access status %d", recorder.Code)
	}
}

func TestDashboardReadsOnlyTheLatestLogLines(t *testing.T) {
	path := filepath.Join(t.TempDir(), "broker.log")
	var content strings.Builder
	for index := 0; index < 2000; index++ {
		content.WriteString("ancienne ligne de journal suffisamment longue\n")
	}
	content.WriteString("ligne finale un\nligne finale deux\n")
	if err := os.WriteFile(path, []byte(content.String()), 0o600); err != nil {
		t.Fatal(err)
	}
	lines := recentDashboardLogs(path, 2)
	if len(lines) != 2 || lines[0] != "ligne finale un" || lines[1] != "ligne finale deux" {
		t.Fatalf("unexpected log tail: %#v", lines)
	}
}

func TestDashboardShowsMutedPhoneNotifications(t *testing.T) {
	state := dashboardState{Online: true, Snapshot: brokerSnapshot{Push: pushStatus{Enabled: true, Devices: 2}}}
	rendered := renderDashboard(state, 100, false, "")
	if !strings.Contains(rendered, "Notifications du Bridge désactivées  alertes Eilik conservées") || !strings.Contains(rendered, "[n] Notifications du Bridge") {
		t.Fatalf("notification toggle not visible: %s", rendered)
	}
}
