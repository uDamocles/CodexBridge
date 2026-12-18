package main

import (
	"bytes"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

func useTemporaryTunnelConfig(t *testing.T) string {
	t.Helper()
	directory := t.TempDir()
	t.Setenv("CODEX_BRIDGE_CONFIG_DIR", directory)
	t.Setenv("HOME", directory)
	return directory
}

func TestLoadOrCreateTunnelConfigGeneratesProtectedServerConfig(t *testing.T) {
	directory := useTemporaryTunnelConfig(t)
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Address != defaultTunnelAddress || cfg.ListenPort != defaultTunnelPort {
		t.Fatalf("unexpected defaults: %+v", cfg)
	}
	if _, err := wgtypes.ParseKey(cfg.PrivateKey); err != nil {
		t.Fatalf("generated private key is invalid: %v", err)
	}
	info, err := os.Stat(filepath.Join(directory, tunnelConfigFile))
	if err != nil {
		t.Fatal(err)
	}
	if permissions := info.Mode().Perm(); permissions != 0600 {
		t.Fatalf("config permissions = %o, want 600", permissions)
	}
}

func TestPhoneCommandsAssignAddressesAndRevokePeers(t *testing.T) {
	useTemporaryTunnelConfig(t)
	firstKey, _ := wgtypes.GeneratePrivateKey()
	secondKey, _ := wgtypes.GeneratePrivateKey()
	var output bytes.Buffer
	if err := addPhone([]string{"--name", "Pixel", "--public-key", firstKey.PublicKey().String(), "--endpoint", "bridge.example:51820"}, &output); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(output.String(), "10.14.0.2/32") || !strings.Contains(output.String(), "bridge.example:51820") {
		t.Fatalf("incomplete setup output: %s", output.String())
	}
	output.Reset()
	if err := addPhone([]string{"--name", "Galaxy", "--public-key", secondKey.PublicKey().String()}, &output); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(output.String(), "10.14.0.3/32") {
		t.Fatalf("second address was not assigned automatically: %s", output.String())
	}
	if err := removePhone([]string{"--name", "Pixel"}, &output); err != nil {
		t.Fatal(err)
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Peers) != 1 || cfg.Peers[0].Name != "Galaxy" {
		t.Fatalf("unexpected peers after revoke: %+v", cfg.Peers)
	}
	if next, err := cfg.nextPhoneAddress(); err != nil || next != "10.14.0.2/32" {
		t.Fatalf("released address was not reused: next=%q err=%v", next, err)
	}
}

func TestResetTunnelEndpointRedetectsWithoutChangingKeysOrPhones(t *testing.T) {
	useTemporaryTunnelConfig(t)
	serverKey, _ := wgtypes.GeneratePrivateKey()
	phoneKey, _ := wgtypes.GeneratePrivateKey()
	original := tunnelConfig{
		PrivateKey: serverKey.String(),
		Address:    defaultTunnelAddress,
		ListenPort: defaultTunnelPort,
		Endpoint:   "old.example.test:51820",
		Peers: []tunnelPeer{{
			Name:      "Pixel",
			PublicKey: phoneKey.PublicKey().String(),
			Address:   "10.14.0.2/32",
		}},
	}
	if err := saveTunnelConfig(original); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_BRIDGE_PUBLIC_IP_URL", "https://public-ip.test")
	previousHTTPClient := publicIPHTTPClient
	publicIPHTTPClient = &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		return &http.Response{
			StatusCode: http.StatusOK,
			Body:       io.NopCloser(strings.NewReader("8.8.4.4\n")),
			Header:     make(http.Header),
		}, nil
	})}
	t.Cleanup(func() { publicIPHTTPClient = previousHTTPClient })

	var output bytes.Buffer
	if err := resetTunnelEndpoint(nil, &output); err != nil {
		t.Fatal(err)
	}
	updated, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if updated.Endpoint != "8.8.4.4:51820" {
		t.Fatalf("endpoint was not refreshed: %q", updated.Endpoint)
	}
	if updated.PrivateKey != original.PrivateKey || len(updated.Peers) != 1 || updated.Peers[0] != original.Peers[0] {
		t.Fatalf("reset changed tunnel identity or phones: %+v", updated)
	}
	if !strings.Contains(output.String(), "Endpoint WireGuard mis à jour") ||
		!strings.Contains(output.String(), "conservent leur ancien endpoint") {
		t.Fatalf("incomplete reset output: %q", output.String())
	}
}

func TestResetTunnelEndpointKeepsCurrentValueWhenDetectionFails(t *testing.T) {
	useTemporaryTunnelConfig(t)
	serverKey, _ := wgtypes.GeneratePrivateKey()
	original := tunnelConfig{
		PrivateKey: serverKey.String(),
		Address:    defaultTunnelAddress,
		ListenPort: defaultTunnelPort,
		Endpoint:   "working.example.test:51820",
		Peers:      []tunnelPeer{},
	}
	if err := saveTunnelConfig(original); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CODEX_BRIDGE_PUBLIC_IP_URL", "https://public-ip.test")
	previousHTTPClient := publicIPHTTPClient
	publicIPHTTPClient = &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		return nil, errors.New("lookup unavailable")
	})}
	t.Cleanup(func() { publicIPHTTPClient = previousHTTPClient })

	if err := resetTunnelEndpoint(nil, io.Discard); err == nil || !strings.Contains(err.Error(), "configuration actuelle conservée") {
		t.Fatalf("unexpected reset error: %v", err)
	}
	updated, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if updated.Endpoint != original.Endpoint {
		t.Fatalf("failed detection replaced the working endpoint: %q", updated.Endpoint)
	}
}

func TestTunnelIPCConfigurationContainsEveryPhone(t *testing.T) {
	serverKey, _ := wgtypes.GeneratePrivateKey()
	phoneKey, _ := wgtypes.GeneratePrivateKey()
	cfg := tunnelConfig{
		PrivateKey: serverKey.String(),
		Address:    defaultTunnelAddress,
		ListenPort: 51820,
		Peers: []tunnelPeer{{
			Name:      "Pixel",
			PublicKey: phoneKey.PublicKey().String(),
			Address:   "10.14.0.2/32",
		}},
	}
	ipc := cfg.ipcConfiguration()
	for _, expected := range []string{"listen_port=51820", "replace_peers=true", "allowed_ip=10.14.0.2/32"} {
		if !strings.Contains(ipc, expected) {
			t.Fatalf("IPC configuration does not contain %q: %s", expected, ipc)
		}
	}
	if strings.Contains(ipc, serverKey.String()) || strings.Contains(ipc, phoneKey.PublicKey().String()) {
		t.Fatal("IPC keys must use the WireGuard hexadecimal UAPI encoding")
	}
}

func TestLoadOrCreateTunnelConfigImportsInlineLegacyKeyAndPeers(t *testing.T) {
	configDirectory := useTemporaryTunnelConfig(t)
	home := t.TempDir()
	t.Setenv("HOME", home)
	legacyDirectory := filepath.Join(home, ".config", "wireguard")
	if err := os.MkdirAll(legacyDirectory, 0700); err != nil {
		t.Fatal(err)
	}
	serverKey, _ := wgtypes.GeneratePrivateKey()
	phoneKey, _ := wgtypes.GeneratePrivateKey()
	legacy := "[Interface]\nPrivateKey = " + serverKey.String() + "\nAddress = 10.14.0.1/24\nListenPort = 51821\n\n# Pixel\n[Peer]\nPublicKey = " + phoneKey.PublicKey().String() + "\nAllowedIPs = 10.14.0.2/32\n"
	if err := os.WriteFile(filepath.Join(legacyDirectory, "wg-codex.conf"), []byte(legacy), 0600); err != nil {
		t.Fatal(err)
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.PrivateKey != serverKey.String() || cfg.ListenPort != 51821 {
		t.Fatalf("legacy interface was not imported: %+v", cfg)
	}
	if len(cfg.Peers) != 1 || cfg.Peers[0].Name != "Pixel" || cfg.Peers[0].Address != "10.14.0.2/32" {
		t.Fatalf("legacy peer was not imported: %+v", cfg.Peers)
	}
	if _, err := os.Stat(filepath.Join(configDirectory, tunnelConfigFile)); err != nil {
		t.Fatalf("migrated config was not persisted: %v", err)
	}
}

func TestEmbeddedTunnelStartsWithoutCreatingAHostInterface(t *testing.T) {
	useTemporaryTunnelConfig(t)
	probe, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Skipf("sandbox does not allow local UDP sockets: %v", err)
	}
	port := probe.LocalAddr().(*net.UDPAddr).Port
	_ = probe.Close()
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		t.Fatal(err)
	}
	cfg.ListenPort = port
	if err := saveTunnelConfig(cfg); err != nil {
		t.Fatal(err)
	}
	tunnel, err := startEmbeddedTunnel()
	if err != nil {
		t.Fatal(err)
	}
	defer tunnel.Close()
	listener, err := tunnel.ListenTCP("10.14.0.1:8787")
	if err != nil {
		t.Fatal(err)
	}
	_ = listener.Close()
}
