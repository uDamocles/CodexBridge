package main

import (
	"context"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

func TestPhoneCanReachHTTPThroughEmbeddedWireGuard(t *testing.T) {
	useTemporaryTunnelConfig(t)
	probe, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Skipf("sandbox does not allow local UDP sockets: %v", err)
	}
	serverPort := probe.LocalAddr().(*net.UDPAddr).Port
	_ = probe.Close()

	serverPrivate, _ := wgtypes.GeneratePrivateKey()
	phonePrivate, _ := wgtypes.GeneratePrivateKey()
	serverConfig := tunnelConfig{
		PrivateKey: serverPrivate.String(),
		Address:    defaultTunnelAddress,
		ListenPort: serverPort,
		Peers: []tunnelPeer{{
			Name:      "Integration phone",
			PublicKey: phonePrivate.PublicKey().String(),
			Address:   "10.14.0.2/32",
		}},
	}
	if err := saveTunnelConfig(serverConfig); err != nil {
		t.Fatal(err)
	}
	serverTunnel, err := startEmbeddedTunnel()
	if err != nil {
		t.Fatal(err)
	}
	defer serverTunnel.Close()
	listener, err := serverTunnel.ListenTCP("10.14.0.1:8787")
	if err != nil {
		t.Fatal(err)
	}
	httpServer := &http.Server{Handler: http.HandlerFunc(func(response http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(response, "codex-bridge")
	})}
	go func() { _ = httpServer.Serve(listener) }()
	defer httpServer.Close()

	phoneTUN, phoneNetwork, err := netstack.CreateNetTUN(
		[]netip.Addr{netip.MustParseAddr("10.14.0.2")}, nil, 1420,
	)
	if err != nil {
		t.Fatal(err)
	}
	phoneDevice := device.NewDevice(phoneTUN, conn.NewDefaultBind(), device.NewLogger(device.LogLevelError, "test phone: "))
	defer phoneDevice.Close()
	serverPublic := serverPrivate.PublicKey()
	phoneIPC := fmt.Sprintf(
		"private_key=%s\npublic_key=%s\nallowed_ip=10.14.0.1/32\nendpoint=127.0.0.1:%d\npersistent_keepalive_interval=1\n",
		hex.EncodeToString(phonePrivate[:]),
		hex.EncodeToString(serverPublic[:]),
		serverPort,
	)
	if err := phoneDevice.IpcSet(phoneIPC); err != nil {
		t.Fatal(err)
	}
	if err := phoneDevice.Up(); err != nil {
		t.Fatal(err)
	}

	client := &http.Client{
		Transport: &http.Transport{
			DialContext: func(ctx context.Context, _, address string) (net.Conn, error) {
				host, portText, _ := net.SplitHostPort(address)
				port, _ := strconv.Atoi(portText)
				return phoneNetwork.DialContextTCP(ctx, &net.TCPAddr{IP: net.ParseIP(host), Port: port})
			},
		},
		Timeout: 3 * time.Second,
	}
	response, err := client.Get("http://10.14.0.1:8787/healthz")
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	body, _ := io.ReadAll(response.Body)
	if string(body) != "codex-bridge" {
		t.Fatalf("unexpected response through tunnel: %q", body)
	}
}
