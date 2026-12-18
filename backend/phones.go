package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"net/netip"
	"os"
	"sort"
	"strings"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

func runPhoneCommand(arguments []string) error {
	if len(arguments) == 0 {
		return phoneUsageError()
	}
	switch arguments[0] {
	case "add":
		return addPhone(arguments[1:], os.Stdout)
	case "list":
		return listPhones(arguments[1:], os.Stdout)
	case "remove":
		return removePhone(arguments[1:], os.Stdout)
	case "reset-endpoint":
		return resetTunnelEndpoint(arguments[1:], os.Stdout)
	case "server":
		return showTunnelServer(arguments[1:], os.Stdout)
	default:
		return phoneUsageError()
	}
}

func phoneUsageError() error {
	return errors.New("usage: codex-mobile-bridge phone {add|list|remove|reset-endpoint|server}")
}

func addPhone(arguments []string, output io.Writer) error {
	flags := flag.NewFlagSet("phone add", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	name := flags.String("name", "", "device name")
	publicKeyText := flags.String("public-key", "", "device WireGuard public key")
	address := flags.String("address", "", "optional device WireGuard address")
	endpoint := flags.String("endpoint", "", "public server endpoint shown in setup instructions")
	if err := flags.Parse(arguments); err != nil {
		return err
	}
	if flags.NArg() != 0 || strings.TrimSpace(*name) == "" || strings.TrimSpace(*publicKeyText) == "" {
		return errors.New("usage: phone add --name NAME --public-key KEY [--address 10.14.0.X/32] [--endpoint HOST:PORT]")
	}
	publicKey, err := wgtypes.ParseKey(strings.TrimSpace(*publicKeyText))
	if err != nil || publicKey == (wgtypes.Key{}) {
		return errors.New("the device WireGuard public key is invalid")
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return err
	}
	for _, peer := range cfg.Peers {
		if peer.PublicKey == publicKey.String() {
			return fmt.Errorf("this public key already belongs to %q", peer.Name)
		}
	}
	phoneAddress := strings.TrimSpace(*address)
	if phoneAddress == "" {
		phoneAddress, err = cfg.nextPhoneAddress()
		if err != nil {
			return err
		}
	} else {
		prefix, parseErr := netip.ParsePrefix(phoneAddress)
		if parseErr != nil || prefix.Bits() != 32 || !isPhoneAddress(prefix.Addr()) {
			return errors.New("the device address must be between 10.14.0.2/32 and 10.14.0.254/32")
		}
		for _, peer := range cfg.Peers {
			if peer.Address == phoneAddress {
				return fmt.Errorf("address %s already belongs to %q", phoneAddress, peer.Name)
			}
		}
	}
	if value := strings.TrimSpace(*endpoint); value != "" {
		cfg.Endpoint = value
	}
	cfg.Peers = append(cfg.Peers, tunnelPeer{
		Name:      strings.TrimSpace(*name),
		PublicKey: publicKey.String(),
		Address:   phoneAddress,
		CreatedAt: time.Now().UTC(),
	})
	if err := saveTunnelConfig(cfg); err != nil {
		return err
	}
	serverPublicKey, _ := cfg.publicKey()
	fmt.Fprintf(output, "Appareil ajouté : %s\n", strings.TrimSpace(*name))
	fmt.Fprintf(output, "Adresse WireGuard de l’appareil : %s\n", phoneAddress)
	fmt.Fprintf(output, "Clé publique WireGuard du serveur : %s\n", serverPublicKey)
	if cfg.Endpoint != "" {
		fmt.Fprintf(output, "Endpoint WireGuard du serveur : %s\n", cfg.Endpoint)
	} else {
		fmt.Fprintf(output, "Endpoint WireGuard du serveur : <adresse publique ou DNS>:%d\n", cfg.ListenPort)
	}
	fmt.Fprintln(output, "URL du Bridge : http://10.14.0.1:8787")
	return nil
}

func listPhones(arguments []string, output io.Writer) error {
	if len(arguments) != 0 {
		return errors.New("usage: phone list")
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return err
	}
	peers := append([]tunnelPeer(nil), cfg.Peers...)
	sort.Slice(peers, func(left, right int) bool { return peers[left].Address < peers[right].Address })
	if len(peers) == 0 {
		fmt.Fprintln(output, "Aucun appareil autorisé.")
		return nil
	}
	for _, peer := range peers {
		fmt.Fprintf(output, "%s\t%s\t%s\n", peer.Address, peer.Name, peer.PublicKey)
	}
	return nil
}

func removePhone(arguments []string, output io.Writer) error {
	flags := flag.NewFlagSet("phone remove", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	name := flags.String("name", "", "device name")
	publicKeyText := flags.String("public-key", "", "device public key")
	address := flags.String("address", "", "device address")
	if err := flags.Parse(arguments); err != nil {
		return err
	}
	selectors := 0
	if strings.TrimSpace(*name) != "" {
		selectors++
	}
	if strings.TrimSpace(*publicKeyText) != "" {
		selectors++
	}
	if strings.TrimSpace(*address) != "" {
		selectors++
	}
	if flags.NArg() != 0 || selectors != 1 {
		return errors.New("usage: phone remove (--name NAME | --public-key KEY | --address 10.14.0.X/32)")
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return err
	}
	index := -1
	for candidate, peer := range cfg.Peers {
		match := (*name != "" && peer.Name == strings.TrimSpace(*name)) ||
			(*publicKeyText != "" && peer.PublicKey == strings.TrimSpace(*publicKeyText)) ||
			(*address != "" && peer.Address == strings.TrimSpace(*address))
		if match {
			if index >= 0 {
				return errors.New("the selector matches several devices; use the public key or address")
			}
			index = candidate
		}
	}
	if index < 0 {
		return errors.New("no matching device")
	}
	removed := cfg.Peers[index]
	cfg.Peers = append(cfg.Peers[:index], cfg.Peers[index+1:]...)
	if err := saveTunnelConfig(cfg); err != nil {
		return err
	}
	fmt.Fprintf(output, "Appareil révoqué : %s (%s)\n", removed.Name, removed.Address)
	if err := newPushDeviceStore(pushDevicesPath()).RemoveDevice(removed.PublicKey); err != nil {
		fmt.Fprintf(output, "Avertissement : jeton push non retiré : %v\n", err)
	}
	return nil
}

func resetTunnelEndpoint(arguments []string, output io.Writer) error {
	if len(arguments) != 0 {
		return errors.New("usage: phone reset-endpoint")
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return err
	}
	previousEndpoint := strings.TrimSpace(cfg.Endpoint)
	candidate := cfg
	candidate.Endpoint = ""
	endpoint, err := candidate.phoneEnrollmentEndpoint()
	if err != nil {
		return fmt.Errorf("redétecter l’endpoint WireGuard (configuration actuelle conservée): %w", err)
	}
	if err := saveTunnelConfig(candidate); err != nil {
		return err
	}
	if previousEndpoint == endpoint {
		fmt.Fprintf(output, "Endpoint WireGuard vérifié et conservé : %s\n", endpoint)
	} else {
		fmt.Fprintf(output, "Endpoint WireGuard mis à jour : %s\n", endpoint)
	}
	if len(candidate.Peers) > 0 {
		fmt.Fprintln(output, "Les appareils déjà configurés conservent leur ancien endpoint jusqu’à leur réenrôlement.")
	}
	return nil
}

func showTunnelServer(arguments []string, output io.Writer) error {
	if len(arguments) != 0 {
		return errors.New("usage: phone server")
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return err
	}
	publicKey, _ := cfg.publicKey()
	fmt.Fprintf(output, "Clé publique WireGuard du serveur : %s\n", publicKey)
	fmt.Fprintf(output, "Port UDP : %d\n", cfg.ListenPort)
	if cfg.Endpoint != "" {
		fmt.Fprintf(output, "Endpoint : %s\n", cfg.Endpoint)
	}
	fmt.Fprintf(output, "Appareils autorisés : %d\n", len(cfg.Peers))
	return nil
}
