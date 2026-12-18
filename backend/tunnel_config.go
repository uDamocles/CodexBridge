package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

const (
	defaultTunnelAddress = "10.14.0.1/24"
	defaultTunnelPort    = 51820
	defaultPublicIPURL   = "https://api.ipify.org"
	tunnelConfigFile     = "wireguard.json"
)

var publicIPHTTPClient = &http.Client{Timeout: 5 * time.Second}

type tunnelPeer struct {
	Name      string    `json:"name"`
	PublicKey string    `json:"publicKey"`
	Address   string    `json:"address"`
	CreatedAt time.Time `json:"createdAt"`
}

type tunnelConfig struct {
	PrivateKey string       `json:"privateKey"`
	Address    string       `json:"address"`
	ListenPort int          `json:"listenPort"`
	Endpoint   string       `json:"endpoint,omitempty"`
	Peers      []tunnelPeer `json:"peers"`
}

func tunnelConfigPath() string {
	return filepath.Join(bridgeConfigDirectory(), tunnelConfigFile)
}

func bridgeConfigDirectory() string {
	if directory := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_CONFIG_DIR")); directory != "" {
		return directory
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return "."
	}
	return filepath.Join(home, ".config", "codex-bridge")
}

func loadOrCreateTunnelConfig() (tunnelConfig, error) {
	path := tunnelConfigPath()
	content, err := os.ReadFile(path)
	if err == nil {
		var cfg tunnelConfig
		if err := json.Unmarshal(content, &cfg); err != nil {
			return tunnelConfig{}, fmt.Errorf("decode %s: %w", path, err)
		}
		if err := validateTunnelConfig(cfg); err != nil {
			return tunnelConfig{}, fmt.Errorf("validate %s: %w", path, err)
		}
		return cfg, nil
	}
	if !errors.Is(err, os.ErrNotExist) {
		return tunnelConfig{}, fmt.Errorf("read %s: %w", path, err)
	}

	cfg, imported, err := importLegacyTunnelConfig()
	if err != nil {
		return tunnelConfig{}, err
	}
	if !imported {
		privateKey, err := wgtypes.GeneratePrivateKey()
		if err != nil {
			return tunnelConfig{}, fmt.Errorf("generate WireGuard server key: %w", err)
		}
		cfg = tunnelConfig{
			PrivateKey: privateKey.String(),
			Address:    defaultTunnelAddress,
			ListenPort: defaultTunnelPort,
			Peers:      []tunnelPeer{},
		}
	}
	if err := saveTunnelConfig(cfg); err != nil {
		return tunnelConfig{}, err
	}
	return cfg, nil
}

func saveTunnelConfig(cfg tunnelConfig) error {
	if err := validateTunnelConfig(cfg); err != nil {
		return err
	}
	directory := bridgeConfigDirectory()
	if err := os.MkdirAll(directory, 0700); err != nil {
		return fmt.Errorf("create WireGuard config directory: %w", err)
	}
	if err := os.Chmod(directory, 0700); err != nil {
		return fmt.Errorf("protect WireGuard config directory: %w", err)
	}
	encoded, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return fmt.Errorf("encode WireGuard config: %w", err)
	}
	encoded = append(encoded, '\n')
	path := tunnelConfigPath()
	temporary := path + ".tmp"
	if err := os.WriteFile(temporary, encoded, 0600); err != nil {
		return fmt.Errorf("write WireGuard config: %w", err)
	}
	if err := os.Chmod(temporary, 0600); err != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("protect WireGuard config: %w", err)
	}
	if err := os.Rename(temporary, path); err != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("replace WireGuard config: %w", err)
	}
	return nil
}

func validateTunnelConfig(cfg tunnelConfig) error {
	privateKey, err := wgtypes.ParseKey(strings.TrimSpace(cfg.PrivateKey))
	if err != nil || privateKey == (wgtypes.Key{}) {
		return errors.New("invalid WireGuard server private key")
	}
	prefix, err := netip.ParsePrefix(strings.TrimSpace(cfg.Address))
	if err != nil || !prefix.Addr().Is4() || prefix.Bits() != 24 || prefix.Addr() != netip.MustParseAddr("10.14.0.1") {
		return errors.New("WireGuard server address must be 10.14.0.1/24")
	}
	if cfg.ListenPort < 1 || cfg.ListenPort > 65535 {
		return errors.New("WireGuard listen port must be between 1 and 65535")
	}
	addresses := make(map[netip.Addr]struct{}, len(cfg.Peers))
	keys := make(map[string]struct{}, len(cfg.Peers))
	for _, peer := range cfg.Peers {
		key, err := wgtypes.ParseKey(strings.TrimSpace(peer.PublicKey))
		if err != nil || key == (wgtypes.Key{}) {
			return fmt.Errorf("invalid public key for device %q", peer.Name)
		}
		prefix, err := netip.ParsePrefix(strings.TrimSpace(peer.Address))
		if err != nil || prefix.Bits() != 32 || !isPhoneAddress(prefix.Addr()) {
			return fmt.Errorf("invalid address for device %q", peer.Name)
		}
		if _, exists := addresses[prefix.Addr()]; exists {
			return fmt.Errorf("duplicate device address %s", prefix.Addr())
		}
		if _, exists := keys[key.String()]; exists {
			return fmt.Errorf("duplicate device public key %s", key.String())
		}
		addresses[prefix.Addr()] = struct{}{}
		keys[key.String()] = struct{}{}
	}
	return nil
}

func isPhoneAddress(address netip.Addr) bool {
	bytes := address.As4()
	return bytes[0] == 10 && bytes[1] == 14 && bytes[2] == 0 && bytes[3] >= 2 && bytes[3] <= 254
}

func (cfg tunnelConfig) publicKey() (string, error) {
	privateKey, err := wgtypes.ParseKey(cfg.PrivateKey)
	if err != nil {
		return "", err
	}
	return privateKey.PublicKey().String(), nil
}

func (cfg tunnelConfig) nextPhoneAddress() (string, error) {
	used := make(map[byte]struct{}, len(cfg.Peers))
	for _, peer := range cfg.Peers {
		prefix, err := netip.ParsePrefix(peer.Address)
		if err == nil && prefix.Addr().Is4() {
			used[prefix.Addr().As4()[3]] = struct{}{}
		}
	}
	for host := 2; host <= 254; host++ {
		if _, exists := used[byte(host)]; !exists {
			return "10.14.0." + strconv.Itoa(host) + "/32", nil
		}
	}
	return "", errors.New("no WireGuard device address remains available")
}

func (cfg *tunnelConfig) phoneEnrollmentEndpoint() (string, error) {
	if endpoint := strings.TrimSpace(cfg.Endpoint); endpoint != "" {
		if !validEnrollmentEndpoint(endpoint) {
			return "", errors.New("l’endpoint WireGuard mémorisé doit utiliser le format hôte:port")
		}
		return endpoint, nil
	}

	if endpoint := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_WIREGUARD_ENDPOINT")); endpoint != "" {
		if !validEnrollmentEndpoint(endpoint) {
			return "", errors.New("CODEX_BRIDGE_WIREGUARD_ENDPOINT doit utiliser le format hôte:port")
		}
		cfg.Endpoint = endpoint
		return endpoint, nil
	}

	lookupURL := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_PUBLIC_IP_URL"))
	if lookupURL == "" {
		lookupURL = defaultPublicIPURL
	}
	request, err := http.NewRequest(http.MethodGet, lookupURL, nil)
	if err != nil {
		return "", fmt.Errorf("préparer la détection automatique de l’endpoint public: %w", err)
	}
	request.Header.Set("User-Agent", "Codex-Bridge/1.0")
	response, err := publicIPHTTPClient.Do(request)
	if err != nil {
		return "", fmt.Errorf("détecter automatiquement l’endpoint public: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode < http.StatusOK || response.StatusCode >= http.StatusMultipleChoices {
		return "", fmt.Errorf("détecter automatiquement l’endpoint public: réponse HTTP %d", response.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(response.Body, 65))
	if err != nil {
		return "", fmt.Errorf("lire l’adresse publique détectée: %w", err)
	}
	publicAddress, err := netip.ParseAddr(strings.TrimSpace(string(body)))
	sharedAddressRange := netip.MustParsePrefix("100.64.0.0/10")
	if err != nil || !publicAddress.Is4() || !publicAddress.IsGlobalUnicast() ||
		publicAddress.IsPrivate() || sharedAddressRange.Contains(publicAddress) {
		return "", errors.New("la détection automatique n’a pas retourné une adresse IPv4 publique utilisable")
	}
	endpoint := publicAddress.String() + ":" + strconv.Itoa(cfg.ListenPort)
	cfg.Endpoint = endpoint
	return endpoint, nil
}

func importLegacyTunnelConfig() (tunnelConfig, bool, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return tunnelConfig{}, false, nil
	}
	cfg := tunnelConfig{
		Address:    defaultTunnelAddress,
		ListenPort: defaultTunnelPort,
		Peers:      []tunnelPeer{},
	}
	legacyPaths := []string{
		strings.TrimSpace(os.Getenv("CODEX_BRIDGE_LEGACY_WIREGUARD_CONFIG")),
		filepath.Join(home, ".config", "wireguard", "wg-codex.conf"),
		"/etc/wireguard/wg-codex.conf",
	}
	for _, legacyPath := range legacyPaths {
		if legacyPath == "" {
			continue
		}
		if file, openErr := os.Open(legacyPath); openErr == nil {
			parseLegacyConfig(file, &cfg)
			_ = file.Close()
			break
		}
	}

	privateKeyPath := filepath.Join(home, ".config", "wireguard", "codex-host.private")
	if cfg.PrivateKey == "" {
		privateKeyBytes, readErr := os.ReadFile(privateKeyPath)
		if readErr == nil {
			cfg.PrivateKey = strings.TrimSpace(string(privateKeyBytes))
		} else if !errors.Is(readErr, os.ErrNotExist) && !errors.Is(readErr, os.ErrPermission) {
			return tunnelConfig{}, false, fmt.Errorf("read legacy WireGuard key: %w", readErr)
		}
	}
	if cfg.PrivateKey == "" {
		return tunnelConfig{}, false, nil
	}
	if _, err := wgtypes.ParseKey(cfg.PrivateKey); err != nil {
		return tunnelConfig{}, false, fmt.Errorf("parse legacy WireGuard key: %w", err)
	}
	return cfg, true, nil
}

func parseLegacyConfig(input io.Reader, cfg *tunnelConfig) {
	scanner := bufio.NewScanner(input)
	var peer *tunnelPeer
	pendingName := ""
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		switch {
		case strings.HasPrefix(line, "#"):
			pendingName = strings.TrimSpace(strings.TrimPrefix(line, "#"))
		case line == "[Peer]":
			if peer != nil && peer.PublicKey != "" && peer.Address != "" {
				cfg.Peers = append(cfg.Peers, *peer)
			}
			peer = &tunnelPeer{Name: pendingName, CreatedAt: time.Now().UTC()}
			pendingName = ""
		case strings.HasPrefix(line, "ListenPort"):
			if parts := strings.SplitN(line, "=", 2); len(parts) == 2 {
				if port, err := strconv.Atoi(strings.TrimSpace(parts[1])); err == nil {
					cfg.ListenPort = port
				}
			}
		case peer == nil && strings.HasPrefix(line, "PrivateKey"):
			if parts := strings.SplitN(line, "=", 2); len(parts) == 2 {
				cfg.PrivateKey = strings.TrimSpace(parts[1])
			}
		case peer != nil && strings.HasPrefix(line, "PublicKey"):
			if parts := strings.SplitN(line, "=", 2); len(parts) == 2 {
				peer.PublicKey = strings.TrimSpace(parts[1])
			}
		case peer != nil && strings.HasPrefix(line, "AllowedIPs"):
			if parts := strings.SplitN(line, "=", 2); len(parts) == 2 {
				peer.Address = strings.TrimSpace(strings.Split(parts[1], ",")[0])
			}
		}
	}
	if peer != nil && peer.PublicKey != "" && peer.Address != "" {
		cfg.Peers = append(cfg.Peers, *peer)
	}
	for index := range cfg.Peers {
		if cfg.Peers[index].Name == "" {
			cfg.Peers[index].Name = fmt.Sprintf("Appareil %d", index+1)
		}
	}
}
