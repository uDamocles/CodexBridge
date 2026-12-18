package main

import (
	"encoding/hex"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun"
	"golang.zx2c4.com/wireguard/tun/netstack"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

type embeddedTunnel struct {
	device  *device.Device
	tun     tun.Device
	network *netstack.Net
	config  tunnelConfig
}

func startEmbeddedTunnel() (*embeddedTunnel, error) {
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return nil, err
	}
	return startEmbeddedTunnelWithConfig(cfg)
}

func startEmbeddedTunnelWithConfig(cfg tunnelConfig) (*embeddedTunnel, error) {
	prefix, _ := netip.ParsePrefix(cfg.Address)
	tunDevice, network, err := netstack.CreateNetTUN([]netip.Addr{prefix.Addr()}, nil, 1420)
	if err != nil {
		return nil, fmt.Errorf("create userspace WireGuard network: %w", err)
	}
	wireGuardDevice := device.NewDevice(
		tunDevice,
		conn.NewDefaultBind(),
		device.NewLogger(device.LogLevelError, "Codex Bridge WireGuard: "),
	)
	tunnel := &embeddedTunnel{device: wireGuardDevice, tun: tunDevice, network: network, config: cfg}
	if err := wireGuardDevice.IpcSet(cfg.ipcConfiguration()); err != nil {
		tunnel.Close()
		return nil, fmt.Errorf("configure userspace WireGuard: %w", err)
	}
	if err := wireGuardDevice.Up(); err != nil {
		tunnel.Close()
		return nil, fmt.Errorf("start userspace WireGuard: %w", err)
	}
	return tunnel, nil
}

func (t *embeddedTunnel) ListenTCP(address string) (net.Listener, error) {
	host, portText, err := net.SplitHostPort(address)
	if err != nil {
		return nil, fmt.Errorf("invalid broker address: %w", err)
	}
	port, err := strconv.Atoi(portText)
	if err != nil {
		return nil, fmt.Errorf("invalid broker port: %w", err)
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return nil, fmt.Errorf("invalid broker IP: %w", err)
	}
	configured, _ := netip.ParsePrefix(t.config.Address)
	if ip != configured.Addr() {
		return nil, fmt.Errorf("broker address %s must use embedded WireGuard IP %s", ip, configured.Addr())
	}
	listener, err := t.network.ListenTCPAddrPort(netip.AddrPortFrom(ip, uint16(port)))
	if err != nil {
		return nil, err
	}
	return listener, nil
}

func (t *embeddedTunnel) Close() {
	if t.device != nil {
		t.device.Close()
		t.device = nil
		t.tun = nil // device.Close owns and closes the TUN implementation.
	} else if t.tun != nil {
		_ = t.tun.Close()
		t.tun = nil
	}
}

func (cfg tunnelConfig) ipcConfiguration() string {
	privateKey, _ := wgtypes.ParseKey(cfg.PrivateKey)
	var builder strings.Builder
	fmt.Fprintf(&builder, "private_key=%s\n", hex.EncodeToString(privateKey[:]))
	fmt.Fprintf(&builder, "listen_port=%d\n", cfg.ListenPort)
	builder.WriteString("replace_peers=true\n")
	for _, peer := range cfg.Peers {
		publicKey, _ := wgtypes.ParseKey(peer.PublicKey)
		fmt.Fprintf(&builder, "public_key=%s\n", hex.EncodeToString(publicKey[:]))
		fmt.Fprintf(&builder, "allowed_ip=%s\n", peer.Address)
	}
	return builder.String()
}
