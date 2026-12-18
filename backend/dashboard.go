package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"

	qrcode "github.com/skip2/go-qrcode"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

const dashboardRefreshInterval = 2 * time.Second

type dashboardView uint8

const (
	dashboardMainView dashboardView = iota
	dashboardPhonesView
	dashboardTunnelSecretsView
)

type dashboardState struct {
	Now         time.Time
	Online      bool
	Snapshot    brokerSnapshot
	Preferences sleepInhibitionStatus
	Tunnel      *tunnelConfig
	BackendErr  string
	TunnelErr   string
	Logs        []string
}

type dashboardClient struct {
	token       string
	controlAddr string
	logFile     string
	httpClient  *http.Client
}

const phoneEnrollmentKind = "codex-bridge-phone"

type phoneEnrollment struct {
	Kind                   string `json:"t"`
	Version                int    `json:"v"`
	Name                   string `json:"n"`
	BaseURL                string `json:"u"`
	Token                  string `json:"k"`
	WireGuardAddress       string `json:"a"`
	WireGuardEndpoint      string `json:"e"`
	WireGuardPrivateKey    string `json:"x"`
	WireGuardPublicKey     string `json:"y"`
	WireGuardPeerPublicKey string `json:"s"`
}

func runDashboard(arguments []string) error {
	if len(arguments) == 1 && (arguments[0] == "-h" || arguments[0] == "--help") {
		fmt.Println("Usage : codex-mobile-bridge dashboard [--once|--window]")
		fmt.Println("  --once    affiche un instantané puis quitte")
		fmt.Println("  --window  ouvre un terminal séparé et minimisable")
		return nil
	}
	flags := flag.NewFlagSet("dashboard", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	once := flags.Bool("once", false, "affiche un instantané puis quitte")
	window := flags.Bool("window", false, "ouvre le tableau de bord dans un terminal séparé")
	if err := flags.Parse(arguments); err != nil || flags.NArg() != 0 {
		return errors.New("usage: codex-mobile-bridge dashboard [--once|--window]")
	}
	if *window {
		return openDashboardWindow()
	}

	token := hostToken()
	if len(token) < 32 {
		return errors.New("CODEX_BRIDGE_TOKEN must contain at least 32 characters")
	}
	client := dashboardClient{
		token:       token,
		controlAddr: envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress),
		logFile:     strings.TrimSpace(os.Getenv("CODEX_BRIDGE_LOG_FILE")),
		httpClient:  &http.Client{Timeout: 1500 * time.Millisecond},
	}
	if *once {
		fmt.Print(renderDashboard(client.load(), dashboardWidth(), false, ""))
		return nil
	}
	return runInteractiveDashboard(client)
}

func (c dashboardClient) load() dashboardState {
	state := dashboardState{Now: time.Now()}
	if err := c.getJSON("/internal/v1/snapshot?since=0", &state.Snapshot); err != nil {
		state.BackendErr = err.Error()
		preferences, _, preferenceErr := loadSleepPreferences(sleepSettingsPath())
		if preferenceErr == nil {
			state.Preferences = sleepInhibitionStatus{
				PreventSleep:       preferences.PreventSleep,
				SilentMode:         preferences.SilentMode,
				PhoneNotifications: preferences.PhoneNotifications,
				Supported:          sleepInhibitionSupported(),
			}
		}
	} else {
		state.Online = true
		state.Preferences = state.Snapshot.Settings
	}
	state.Tunnel, state.TunnelErr = readDashboardTunnelConfig()
	state.Logs = recentDashboardLogs(c.logFile, 6)
	return state
}

func (c dashboardClient) getJSON(path string, destination any) error {
	request, err := http.NewRequest(http.MethodGet, "http://"+c.controlAddr+path, nil)
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+c.token)
	response, err := c.httpClient.Do(request)
	if err != nil {
		return fmt.Errorf("backend local indisponible: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 2048))
		return fmt.Errorf("backend local: HTTP %d %s", response.StatusCode, strings.TrimSpace(string(body)))
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 2<<20)).Decode(destination); err != nil {
		return fmt.Errorf("réponse du backend invalide: %w", err)
	}
	return nil
}

func (c dashboardClient) updateSetting(path string, enabled bool) error {
	body, _ := json.Marshal(sleepInhibitionUpdate{Enabled: &enabled})
	request, err := http.NewRequest(http.MethodPost, "http://"+c.controlAddr+path, bytes.NewReader(body))
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+c.token)
	request.Header.Set("Content-Type", "application/json")
	response, err := c.httpClient.Do(request)
	if err != nil {
		return fmt.Errorf("backend local indisponible: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 2048))
		return fmt.Errorf("mise à jour refusée: HTTP %d %s", response.StatusCode, strings.TrimSpace(string(body)))
	}
	return nil
}

func (c dashboardClient) reloadTunnel() error {
	request, err := http.NewRequest(http.MethodPost, "http://"+c.controlAddr+"/internal/v1/tunnel/reload", nil)
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+c.token)
	response, err := c.httpClient.Do(request)
	if err != nil {
		return fmt.Errorf("rechargement du tunnel impossible: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 2048))
		return fmt.Errorf("rechargement du tunnel refusé: HTTP %d %s", response.StatusCode, strings.TrimSpace(string(body)))
	}
	return nil
}

func runInteractiveDashboard(client dashboardClient) error {
	input, output := os.Stdin, os.Stdout
	inputInfo, inputErr := input.Stat()
	outputInfo, outputErr := output.Stat()
	if inputErr != nil || outputErr != nil || inputInfo.Mode()&os.ModeCharDevice == 0 || outputInfo.Mode()&os.ModeCharDevice == 0 {
		return errors.New("un terminal interactif est requis; utilisez --once pour une sortie non interactive")
	}
	restore, err := configureDashboardTerminal(input)
	if err != nil {
		return err
	}
	defer restore()
	fmt.Fprint(output, "\033[?1049h\033[?25l")
	defer fmt.Fprint(output, "\033[?25h\033[?1049l")

	state := client.load()
	message := ""
	view := dashboardMainView
	lastRefresh := time.Time{}
	buffer := make([]byte, 1)
	for {
		if lastRefresh.IsZero() || time.Since(lastRefresh) >= dashboardRefreshInterval {
			state = client.load()
			lastRefresh = time.Now()
		}
		fmt.Fprint(output, "\033[H\033[2J")
		fmt.Fprint(output, renderDashboardView(state, dashboardWidth(), true, message, view, client.token))
		message = ""

		count, readErr := readDashboardKey(input, buffer)
		if readErr != nil && !errors.Is(readErr, io.EOF) {
			return readErr
		}
		if count == 0 {
			continue
		}
		switch buffer[0] {
		case 'q', 'Q', 3:
			return nil
		case 'm', 'M', 'c', 'C':
			view = dashboardMainView
			message = "Les informations sensibles sont masquées."
			fmt.Fprint(output, "\033[H\033[2J")
		case 'p', 'P':
			view = dashboardPhonesView
		case 't', 'T':
			if confirmDashboardAction(input, output, "Afficher la clé privée du tunnel et le jeton partagé ?") {
				view = dashboardTunnelSecretsView
			}
		case 'a', 'A':
			message = addPhoneFromDashboard(input, output, client)
			state = client.load()
			lastRefresh = time.Now()
			view = dashboardPhonesView
		case 'e', 'E':
			if view != dashboardPhonesView {
				break
			}
			if confirmDashboardAction(input, output, "Redétecter l’endpoint des prochains QR codes ? Les appareils actuels ne seront pas modifiés") {
				var resetOutput bytes.Buffer
				if err := resetTunnelEndpoint(nil, &resetOutput); err != nil {
					message = "Échec de la redétection: " + oneLine(err.Error())
				} else {
					message = oneLine(resetOutput.String())
				}
				state = client.load()
				lastRefresh = time.Now()
			}
		case 'r', 'R':
			state = client.load()
			lastRefresh = time.Now()
			message = "État actualisé."
		case 'd', 'D':
			message = runDashboardCommand("CODEX_BRIDGE_START_COMMAND", "Démarrage demandé.")
			state = client.load()
			lastRefresh = time.Now()
		case 'x', 'X':
			if view == dashboardPhonesView {
				var changed bool
				message, changed = removePhoneFromDashboard(input, output)
				if changed {
					if err := client.reloadTunnel(); err != nil {
						message = strings.TrimSpace(message + " Configuration enregistrée, mais " + err.Error())
					} else {
						message = strings.TrimSpace(message + " Tunnel rechargé sans interrompre les conversations.")
					}
				}
				state = client.load()
				lastRefresh = time.Now()
				view = dashboardPhonesView
				break
			}
			if confirmDashboardAction(input, output, "Arrêter complètement le backend ?") {
				message = runDashboardCommand("CODEX_BRIDGE_STOP_COMMAND", "Backend arrêté.")
				state = client.load()
				lastRefresh = time.Now()
			}
		case 'b', 'B':
			if confirmDashboardAction(input, output, "Relancer le backend ?") {
				stopMessage := runDashboardCommand("CODEX_BRIDGE_STOP_COMMAND", "")
				startMessage := runDashboardCommand("CODEX_BRIDGE_START_COMMAND", "Backend relancé.")
				message = strings.TrimSpace(stopMessage + " " + startMessage)
				state = client.load()
				lastRefresh = time.Now()
			}
		case 's', 'S':
			if !state.Online {
				message = "Le backend doit être actif pour changer le mode silencieux."
			} else if err := client.updateSetting("/internal/v1/settings/silent", !state.Preferences.SilentMode); err != nil {
				message = err.Error()
			} else {
				state = client.load()
				lastRefresh = time.Now()
				message = "Mode silencieux mis à jour."
			}
		case 'n', 'N':
			if !state.Online {
				message = "Le backend doit être actif pour changer les notifications du Bridge."
			} else if err := client.updateSetting("/internal/v1/settings/notifications", !state.Preferences.PhoneNotifications); err != nil {
				message = err.Error()
			} else {
				state = client.load()
				lastRefresh = time.Now()
				message = "Notifications du Bridge mises à jour. Les alertes Eilik restent indépendantes."
			}
		case 'v', 'V':
			if !state.Online {
				message = "Le backend doit être actif pour changer la veille."
			} else if err := client.updateSetting("/internal/v1/settings/sleep", !state.Preferences.PreventSleep); err != nil {
				message = err.Error()
			} else {
				state = client.load()
				lastRefresh = time.Now()
				message = "Prévention de la veille mise à jour."
			}
		}
	}
}

func addPhoneFromDashboard(input *os.File, output io.Writer, client dashboardClient) string {
	fmt.Fprint(output, "\033[H\033[2J\033[?25h")
	fmt.Fprintln(output, "AJOUTER UN NOUVEAU APPAREIL")
	fmt.Fprintln(output, "Le backend va générer une identité WireGuard dédiée et toute la configuration mobile.")
	fmt.Fprintln(output, "Appuyez sur Échap pour annuler.")
	fmt.Fprintln(output)

	name, ok := readDashboardLine(input, output, "Nom de l’appareil : ", 100)
	if !ok || strings.TrimSpace(name) == "" {
		fmt.Fprint(output, "\033[?25l")
		return "Ajout de l’appareil annulé."
	}

	enrollment, bitmap, err := createPhoneEnrollment(
		strings.TrimSpace(name),
		strings.TrimSpace(client.token),
	)
	if err != nil {
		fmt.Fprintf(output, "\nÉchec : %s\n", err)
		pauseDashboard(input, output)
		fmt.Fprint(output, "\033[?25l")
		return "L’appareil n’a pas été ajouté : " + oneLine(err.Error())
	}

	if err := client.reloadTunnel(); err != nil {
		var revoked bytes.Buffer
		revokeErr := removePhone([]string{"--public-key", enrollment.WireGuardPublicKey}, &revoked)
		_ = client.reloadTunnel()
		fmt.Fprint(output, "\033[?25l")
		message := "L’appareil n’a pas été ajouté : " + oneLine(err.Error())
		if revokeErr != nil {
			message += "; la révocation automatique a échoué: " + oneLine(revokeErr.Error())
		}
		return message
	}

	fmt.Fprint(output, "\033[H\033[2J")
	fmt.Fprintln(output, "QR CODE D’ENRÔLEMENT · CONTIENT DES SECRETS")
	fmt.Fprintf(output, "Appareil : %s · Adresse : %s\n", enrollment.Name, enrollment.WireGuardAddress)
	fmt.Fprintln(output, "Le tunnel a déjà été rechargé : l’appareil peut se connecter dès que le QR est scanné.")
	fmt.Fprintln(output, "Dans l’application Android, choisissez « Scanner la configuration » puis visez ce QR code.")
	previewCleanup, previewErr := openEnrollmentQRPreview(enrollment)
	if previewCleanup != nil {
		defer previewCleanup()
		fmt.Fprintln(output, "Une image QR carrée a été ouverte séparément : scannez-la en priorité.")
	} else if previewErr != nil {
		fmt.Fprintf(output, "Aperçu graphique indisponible (%s) : utilisez le QR du terminal.\n", oneLine(previewErr.Error()))
	}
	renderEnrollmentQRCode(output, bitmap, previewCleanup != nil)
	fmt.Fprintln(output, "Le QR code contient le jeton partagé et la clé privée de l’appareil.")
	fmt.Fprintln(output, "La clé privée ne sera pas conservée par le backend et ce QR code ne pourra pas être régénéré.")
	fmt.Fprint(output, "\n[Entrée] Masquer le QR après connexion  [Échap] Annuler et révoquer : ")
	if !waitDashboardEnrollmentChoice(input) {
		var revoked bytes.Buffer
		revokeErr := removePhone([]string{"--public-key", enrollment.WireGuardPublicKey}, &revoked)
		fmt.Fprint(output, "\033[H\033[2J\033[?25l")
		if revokeErr != nil {
			return "QR masqué, mais la révocation a échoué: " + oneLine(revokeErr.Error())
		}
		if err := client.reloadTunnel(); err != nil {
			return "Identité révoquée dans la configuration, mais le tunnel actif n’a pas pu être rechargé: " + oneLine(err.Error())
		}
		return "Ajout annulé, identité révoquée et tunnel rechargé sans interrompre les conversations."
	}
	fmt.Fprint(output, "\033[H\033[2J")
	fmt.Fprint(output, "\033[?25l")
	return "Appareil ajouté et QR code masqué. Le tunnel a été rechargé sans interrompre les conversations."
}

func removePhoneFromDashboard(input *os.File, output io.Writer) (string, bool) {
	fmt.Fprint(output, "\033[H\033[2J\033[?25h")
	fmt.Fprintln(output, "SUPPRIMER UN APPAREIL")
	fmt.Fprintln(output, "L’appareil sélectionné perdra immédiatement son accès après le redémarrage du backend.")
	fmt.Fprintln(output, "Appuyez sur Échap pour annuler.")
	fmt.Fprintln(output)

	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		fmt.Fprint(output, "\033[?25l")
		return "Impossible de lire les appareils autorisés : " + oneLine(err.Error()), false
	}
	peers := sortedTunnelPeers(cfg.Peers)
	if len(peers) == 0 {
		fmt.Fprint(output, "\033[?25l")
		return "Aucun appareil autorisé à supprimer.", false
	}
	for index, peer := range peers {
		fmt.Fprintf(output, "%d. %s (%s)\n", index+1, peer.Name, peer.Address)
	}
	fmt.Fprintln(output)
	selection, ok := readDashboardLine(input, output, "Numéro de l’appareil à supprimer : ", 4)
	if !ok {
		fmt.Fprint(output, "\033[?25l")
		return "Suppression annulée.", false
	}
	index, err := strconv.Atoi(strings.TrimSpace(selection))
	if err != nil || index < 1 || index > len(peers) {
		fmt.Fprint(output, "\033[?25l")
		return "Numéro d’appareil invalide. Aucune modification effectuée.", false
	}
	peer := peers[index-1]
	if !confirmDashboardAction(input, output, fmt.Sprintf("Révoquer %s (%s) ?", peer.Name, peer.Address)) {
		fmt.Fprint(output, "\033[?25l")
		return "Suppression annulée.", false
	}

	var removed bytes.Buffer
	if err := removePhone([]string{"--public-key", peer.PublicKey}, &removed); err != nil {
		fmt.Fprint(output, "\033[?25l")
		return "Échec de la suppression: " + oneLine(err.Error()), false
	}
	fmt.Fprint(output, "\033[?25l")
	return strings.TrimSpace(removed.String()), true
}

func sortedTunnelPeers(peers []tunnelPeer) []tunnelPeer {
	sorted := append([]tunnelPeer(nil), peers...)
	sort.Slice(sorted, func(left, right int) bool { return sorted[left].Address < sorted[right].Address })
	return sorted
}

func createPhoneEnrollment(name, sharedToken string) (phoneEnrollment, [][]bool, error) {
	name = strings.TrimSpace(name)
	sharedToken = strings.TrimSpace(sharedToken)
	if name == "" {
		return phoneEnrollment{}, nil, errors.New("le nom de l’appareil est requis")
	}
	if len(sharedToken) < 32 {
		return phoneEnrollment{}, nil, errors.New("le jeton partagé est invalide")
	}
	cfg, err := loadOrCreateTunnelConfig()
	if err != nil {
		return phoneEnrollment{}, nil, err
	}
	endpoint, err := cfg.phoneEnrollmentEndpoint()
	if err != nil {
		return phoneEnrollment{}, nil, err
	}
	for _, peer := range cfg.Peers {
		if strings.EqualFold(strings.TrimSpace(peer.Name), name) {
			return phoneEnrollment{}, nil, fmt.Errorf("un appareil nommé %q est déjà autorisé", name)
		}
	}
	phoneAddress, err := cfg.nextPhoneAddress()
	if err != nil {
		return phoneEnrollment{}, nil, err
	}
	privateKey, err := wgtypes.GeneratePrivateKey()
	if err != nil {
		return phoneEnrollment{}, nil, fmt.Errorf("générer les clés WireGuard de l’appareil : %w", err)
	}
	publicKey := privateKey.PublicKey().String()
	serverPublicKey, err := cfg.publicKey()
	if err != nil {
		return phoneEnrollment{}, nil, fmt.Errorf("calculer la clé publique du serveur: %w", err)
	}
	enrollment := phoneEnrollment{
		Kind:                   phoneEnrollmentKind,
		Version:                2,
		Name:                   name,
		BaseURL:                "http://10.14.0.1:8787",
		Token:                  sharedToken,
		WireGuardAddress:       phoneAddress,
		WireGuardEndpoint:      endpoint,
		WireGuardPrivateKey:    privateKey.String(),
		WireGuardPublicKey:     publicKey,
		WireGuardPeerPublicKey: serverPublicKey,
	}
	code, err := phoneEnrollmentQRCode(enrollment)
	if err != nil {
		return phoneEnrollment{}, nil, fmt.Errorf("encoder l’enrôlement de l’appareil : %w", err)
	}

	cfg.Endpoint = endpoint
	cfg.Peers = append(cfg.Peers, tunnelPeer{
		Name:      name,
		PublicKey: publicKey,
		Address:   phoneAddress,
		CreatedAt: time.Now().UTC(),
	})
	if err := saveTunnelConfig(cfg); err != nil {
		return phoneEnrollment{}, nil, err
	}
	return enrollment, code.Bitmap(), nil
}

func phoneEnrollmentQRCode(enrollment phoneEnrollment) (*qrcode.QRCode, error) {
	encoded, err := encodePhoneEnrollmentQR(enrollment)
	if err != nil {
		return nil, err
	}
	code, err := qrcode.New(encoded, qrcode.Low)
	if err != nil {
		return nil, fmt.Errorf("générer le QR code: %w", err)
	}
	return code, nil
}

func phoneEnrollmentQRCodePNG(enrollment phoneEnrollment, size int) ([]byte, error) {
	code, err := phoneEnrollmentQRCode(enrollment)
	if err != nil {
		return nil, err
	}
	return code.PNG(size)
}

func openEnrollmentQRPreview(enrollment phoneEnrollment) (func(), error) {
	if strings.TrimSpace(os.Getenv("CODEX_BRIDGE_DISABLE_QR_PREVIEW")) != "" {
		return nil, nil
	}
	pngContent, err := phoneEnrollmentQRCodePNG(enrollment, 640)
	if err != nil {
		return nil, err
	}
	file, err := os.CreateTemp("", "codex-bridge-enrollment-*.png")
	if err != nil {
		return nil, fmt.Errorf("créer l’image QR temporaire: %w", err)
	}
	path := file.Name()
	cleanup := func() { _ = os.Remove(path) }
	if err := file.Chmod(0600); err != nil {
		_ = file.Close()
		cleanup()
		return nil, fmt.Errorf("protéger l’image QR temporaire: %w", err)
	}
	if _, err := file.Write(pngContent); err != nil {
		_ = file.Close()
		cleanup()
		return nil, fmt.Errorf("écrire l’image QR temporaire: %w", err)
	}
	if err := file.Close(); err != nil {
		cleanup()
		return nil, fmt.Errorf("fermer l’image QR temporaire: %w", err)
	}

	var command *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		command = exec.Command("/usr/bin/open", "-a", "Preview", path)
	case "linux":
		viewer, lookupErr := exec.LookPath("xdg-open")
		if lookupErr != nil {
			cleanup()
			return nil, errors.New("xdg-open est introuvable")
		}
		command = exec.Command(viewer, path)
	default:
		cleanup()
		return nil, fmt.Errorf("aperçu graphique non pris en charge sur %s", runtime.GOOS)
	}
	if err := command.Start(); err != nil {
		cleanup()
		return nil, fmt.Errorf("ouvrir l’image QR: %w", err)
	}
	go func() { _ = command.Wait() }()
	return cleanup, nil
}

func encodePhoneEnrollmentQR(enrollment phoneEnrollment) (string, error) {
	address, err := netip.ParsePrefix(strings.TrimSpace(enrollment.WireGuardAddress))
	if err != nil || !address.Addr().Is4() || address.Bits() != 32 || !isPhoneAddress(address.Addr()) {
		return "", errors.New("l’adresse WireGuard de l’appareil est invalide")
	}
	phonePrivateKey, err := wgtypes.ParseKey(strings.TrimSpace(enrollment.WireGuardPrivateKey))
	if err != nil {
		return "", errors.New("la clé privée WireGuard de l’appareil est invalide")
	}
	serverPublicKey, err := wgtypes.ParseKey(strings.TrimSpace(enrollment.WireGuardPeerPublicKey))
	if err != nil {
		return "", errors.New("la clé publique WireGuard du serveur est invalide")
	}

	payload := make([]byte, 0, 192)
	appendText := func(label, value string) error {
		encoded := []byte(strings.TrimSpace(value))
		if len(encoded) == 0 || len(encoded) > 255 {
			return fmt.Errorf("%s doit contenir entre 1 et 255 octets", label)
		}
		payload = append(payload, byte(len(encoded)))
		payload = append(payload, encoded...)
		return nil
	}
	if err := appendText("le nom de l’appareil", enrollment.Name); err != nil {
		return "", err
	}
	if err := appendText("l’endpoint WireGuard", enrollment.WireGuardEndpoint); err != nil {
		return "", err
	}
	payload = append(payload, address.Addr().As4()[3])
	if err := appendText("le jeton partagé", enrollment.Token); err != nil {
		return "", err
	}
	payload = append(payload, phonePrivateKey[:]...)
	payload = append(payload, serverPublicKey[:]...)
	return "CB2:" + base64.RawURLEncoding.EncodeToString(payload), nil
}

func validEnrollmentEndpoint(endpoint string) bool {
	endpoint = strings.TrimSpace(endpoint)
	separator := strings.LastIndex(endpoint, ":")
	if separator <= 0 || separator == len(endpoint)-1 {
		return false
	}
	port, err := strconv.Atoi(endpoint[separator+1:])
	return err == nil && port >= 1 && port <= 65535
}

func renderTerminalQRCode(output io.Writer, bitmap [][]bool) {
	for row := 0; row < len(bitmap); row += 2 {
		fmt.Fprint(output, "\033[30;47m")
		for column := range bitmap[row] {
			top := bitmap[row][column]
			bottom := row+1 < len(bitmap) && bitmap[row+1][column]
			switch {
			case top && bottom:
				fmt.Fprint(output, "█")
			case top:
				fmt.Fprint(output, "▀")
			case bottom:
				fmt.Fprint(output, "▄")
			default:
				fmt.Fprint(output, " ")
			}
		}
		fmt.Fprintln(output, "\033[0m")
	}
}

func renderEnrollmentQRCode(output io.Writer, bitmap [][]bool, graphicalPreviewOpened bool) {
	if graphicalPreviewOpened {
		return
	}
	fmt.Fprintln(output)
	renderTerminalQRCode(output, bitmap)
}

func waitDashboardEnrollmentChoice(input *os.File) bool {
	buffer := make([]byte, 1)
	for {
		count, err := input.Read(buffer)
		if err != nil && !errors.Is(err, io.EOF) {
			return false
		}
		if count == 0 {
			continue
		}
		switch buffer[0] {
		case '\r', '\n':
			return true
		case 3, 27:
			return false
		}
	}
}

func readDashboardLine(input *os.File, output io.Writer, prompt string, maximumBytes int) (string, bool) {
	fmt.Fprint(output, prompt)
	value := make([]byte, 0, maximumBytes)
	buffer := make([]byte, 1)
	for {
		count, err := input.Read(buffer)
		if err != nil && !errors.Is(err, io.EOF) {
			return "", false
		}
		if count == 0 {
			continue
		}
		switch buffer[0] {
		case 3, 27:
			fmt.Fprintln(output)
			return "", false
		case '\r', '\n':
			fmt.Fprintln(output)
			return string(value), true
		case 8, 127:
			if len(value) > 0 {
				value = value[:len(value)-1]
				fmt.Fprint(output, "\b \b")
			}
		default:
			if len(value) < maximumBytes && buffer[0] >= 32 {
				value = append(value, buffer[0])
				_, _ = output.Write(buffer[:1])
			}
		}
	}
}

func pauseDashboard(input *os.File, output io.Writer) {
	fmt.Fprint(output, "\nAppuyez sur une touche pour revenir au tableau de bord…")
	buffer := make([]byte, 1)
	for {
		count, err := input.Read(buffer)
		if count > 0 || (err != nil && !errors.Is(err, io.EOF)) {
			fmt.Fprintln(output)
			return
		}
	}
}

func confirmDashboardAction(input *os.File, output io.Writer, question string) bool {
	fmt.Fprintf(output, "\033[H\033[2J%s [o/N] ", question)
	buffer := make([]byte, 1)
	for {
		count, err := input.Read(buffer)
		if err != nil && !errors.Is(err, io.EOF) {
			return false
		}
		if count == 0 {
			continue
		}
		return buffer[0] == 'o' || buffer[0] == 'O'
	}
}

func renderDashboard(state dashboardState, width int, colors bool, message string) string {
	return renderDashboardView(state, width, colors, message, dashboardMainView, "")
}

func renderDashboardView(
	state dashboardState,
	width int,
	colors bool,
	message string,
	view dashboardView,
	sharedToken string,
) string {
	switch view {
	case dashboardPhonesView:
		return renderPhoneConfigurations(state, width, colors, message)
	case dashboardTunnelSecretsView:
		return renderTunnelSecrets(state, width, colors, sharedToken)
	default:
		return renderMainDashboard(state, width, colors, message)
	}
}

func renderMainDashboard(state dashboardState, width int, colors bool, message string) string {
	if width < 72 {
		width = 72
	}
	if width > 140 {
		width = 140
	}
	var output strings.Builder
	green, red, yellow, cyan, reset := "", "", "", "", ""
	if colors {
		green, red, yellow, cyan, reset = "\033[32m", "\033[31m", "\033[33m", "\033[36m", "\033[0m"
	}
	line := strings.Repeat("─", width-2)
	fmt.Fprintf(&output, "┌%s┐\n", line)
	fmt.Fprintf(&output, "│ %-*s │\n", width-4, "CODEX BRIDGE · TABLEAU DE BORD  "+state.Now.Format("02/01/2006 15:04:05"))
	fmt.Fprintf(&output, "└%s┘\n\n", line)
	if state.Online {
		pid := strings.SplitN(state.Snapshot.InstanceID, "-", 2)[0]
		fmt.Fprintf(&output, "%s● ACTIF%s  PID %-8s  API locale http://%s\n", green, reset, pid, envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress))
	} else {
		fmt.Fprintf(&output, "%s● ARRÊTÉ%s  %s\n", red, reset, truncateDashboard(state.BackendErr, width-14))
	}
	if state.Tunnel != nil {
		fmt.Fprintf(&output, "Tunnel WireGuard  UDP %-5d  %d appareil(s) autorisé(s)\n", state.Tunnel.ListenPort, len(state.Tunnel.Peers))
	} else {
		fmt.Fprintf(&output, "Tunnel WireGuard  %s%s%s\n", yellow, truncateDashboard(state.TunnelErr, width-20), reset)
	}
	fmt.Fprintf(&output, "Veille empêchée   %s    Mode silencieux %s\n",
		sleepPreventionStatus(state.Preferences),
		enabledDisabled(state.Preferences.SilentMode),
	)
	if state.Online {
		push := state.Snapshot.Push
		switch {
		case !state.Preferences.PhoneNotifications:
			fmt.Fprintln(&output, "Notifications du Bridge désactivées  alertes Eilik conservées")
		case push.Error != "":
			fmt.Fprintf(&output, "Notifications push %sdésactivées%s  %s\n", yellow, reset, truncateDashboard(push.Error, width-33))
		case push.Enabled:
			fmt.Fprintf(&output, "Notifications push Firebase actives  %d appareil(s) inscrit(s)\n", push.Devices)
		default:
			fmt.Fprintln(&output, "Notifications push désactivées  compte de service Firebase absent")
		}
	}
	if state.Preferences.Error != "" {
		fmt.Fprintf(&output, "%sAvertissement veille: %s%s\n", yellow, truncateDashboard(state.Preferences.Error, width-22), reset)
	}

	fmt.Fprintf(&output, "\n%sCONVERSATIONS (%d)%s\n", cyan, len(state.Snapshot.Sessions), reset)
	if !state.Online {
		fmt.Fprintln(&output, "  Le backend doit être démarré pour afficher les conversations.")
	} else if len(state.Snapshot.Sessions) == 0 {
		fmt.Fprintln(&output, "  Aucune conversation Codex enregistrée.")
	} else {
		sessions := append([]sessionSummary(nil), state.Snapshot.Sessions...)
		sort.SliceStable(sessions, func(left, right int) bool {
			return sessions[left].LastActivity.After(sessions[right].LastActivity)
		})
		for _, session := range sessions {
			status := "PRÊTE"
			statusColor := green
			if session.PendingApprovals > 0 {
				status, statusColor = "ATTENTION", yellow
			} else if session.TurnInProgress {
				status, statusColor = "EN COURS", cyan
			} else if !session.Connected {
				status, statusColor = "HORS LIGNE", red
			}
			name := strings.TrimSpace(session.DisplayName)
			if name == "" {
				name = strings.TrimSpace(session.ProjectName)
			}
			if name == "" {
				name = session.SessionID
			}
			activity := relativeDashboardTime(state.Now, session.LastActivity)
			available := width - 42
			fmt.Fprintf(&output, "  %s%-10s%s %-*s  demandes:%-2d  %s\n",
				statusColor, status, reset, available, truncateDashboard(name, available), session.PendingApprovals, activity)
			for _, approval := range session.Approvals {
				detail := approval.Reason
				if detail == "" {
					detail = approval.Command
				}
				if detail == "" && len(approval.FileChanges) > 0 {
					detail = "Modification de " + approval.FileChanges[0].Path
				}
				if detail == "" {
					detail = approval.Method
				}
				fmt.Fprintf(&output, "             ↳ %s\n", truncateDashboard(oneLine(detail), width-17))
			}
		}
	}

	fmt.Fprintf(&output, "\n%sJOURNAL RÉCENT%s\n", cyan, reset)
	if len(state.Logs) == 0 {
		fmt.Fprintln(&output, "  Aucun journal disponible.")
	} else {
		for _, logLine := range state.Logs {
			fmt.Fprintf(&output, "  %s\n", truncateDashboard(logLine, width-4))
		}
	}
	if message != "" {
		fmt.Fprintf(&output, "\n%s%s%s\n", yellow, truncateDashboard(message, width), reset)
	}
	fmt.Fprintln(&output, "\n[a] Ajouter un appareil  [p] Configurations des appareils  [t] Configuration sensible du tunnel")
	fmt.Fprintln(&output, "[r] Actualiser  [d] Démarrer  [x] Arrêter  [b] Relancer")
	fmt.Fprintln(&output, "[s] Silence  [n] Notifications du Bridge  [v] Empêcher veille  [q] Quitter")
	fmt.Fprintln(&output, "\nActualisation automatique toutes les 2 secondes · quitter le dashboard n’arrête pas le backend")
	return output.String()
}

func renderPhoneConfigurations(state dashboardState, width int, colors bool, message string) string {
	width = normalizedDashboardWidth(width)
	var output strings.Builder
	cyan, yellow, reset := "", "", ""
	if colors {
		cyan, yellow, reset = "\033[36m", "\033[33m", "\033[0m"
	}
	renderDashboardHeader(&output, width, "CONFIGURATIONS DES APPAREILS", state.Now)
	if state.Tunnel == nil {
		fmt.Fprintf(&output, "%sConfiguration WireGuard indisponible : %s%s\n", yellow, state.TunnelErr, reset)
	} else {
		publicKey, err := state.Tunnel.publicKey()
		if err != nil {
			publicKey = "indisponible: " + err.Error()
		}
		endpoint := strings.TrimSpace(state.Tunnel.Endpoint)
		if endpoint == "" {
			endpoint = fmt.Sprintf("<adresse publique ou DNS>:%d", state.Tunnel.ListenPort)
		}
		fmt.Fprintf(&output, "%sPARAMÈTRES COMMUNS À SAISIR DANS L’APPLICATION%s\n", cyan, reset)
		fmt.Fprintln(&output, "  URL du Bridge          http://10.14.0.1:8787")
		fmt.Fprintf(&output, "  Endpoint WireGuard     %s\n", endpoint)
		fmt.Fprintf(&output, "  Clé publique serveur   %s\n", publicKey)
		fmt.Fprintln(&output, "  Jeton partagé          masqué ici · utilisez [t] pour le révéler")

		peers := sortedTunnelPeers(state.Tunnel.Peers)
		fmt.Fprintf(&output, "\n%sAPPAREILS AUTORISÉS (%d)%s\n", cyan, len(peers), reset)
		if len(peers) == 0 {
			fmt.Fprintln(&output, "  Aucun appareil autorisé.")
		}
		for index, peer := range peers {
			fmt.Fprintf(&output, "\n  %d. %s\n", index+1, peer.Name)
			fmt.Fprintf(&output, "     Adresse de l’appareil  %s\n", peer.Address)
			fmt.Fprintf(&output, "     Clé publique           %s\n", peer.PublicKey)
			if !peer.CreatedAt.IsZero() {
				fmt.Fprintf(&output, "     Autorisé le            %s\n", peer.CreatedAt.Local().Format("02/01/2006 15:04:05"))
			}
			fmt.Fprintln(&output, "     Clé privée             stockée uniquement sur cet appareil")
		}
	}
	if message != "" {
		fmt.Fprintf(&output, "\n%s%s%s\n", yellow, truncateDashboard(message, width), reset)
	}
	fmt.Fprintln(&output, "\n[a] Ajouter un appareil  [x] Supprimer un appareil  [e] Redétecter l’endpoint public")
	fmt.Fprintln(&output, "[t] Révéler les secrets  [m] Retour au tableau de bord  [q] Quitter")
	return output.String()
}

func renderTunnelSecrets(state dashboardState, width int, colors bool, sharedToken string) string {
	width = normalizedDashboardWidth(width)
	var output strings.Builder
	red, cyan, reset := "", "", ""
	if colors {
		red, cyan, reset = "\033[31m", "\033[36m", "\033[0m"
	}
	renderDashboardHeader(&output, width, "CONFIGURATION SENSIBLE DU TUNNEL", state.Now)
	fmt.Fprintf(&output, "%sATTENTION · toute personne voyant cet écran peut obtenir un accès au Bridge.%s\n\n", red, reset)
	if state.Tunnel == nil {
		fmt.Fprintf(&output, "Configuration WireGuard indisponible : %s\n", state.TunnelErr)
	} else {
		publicKey, err := state.Tunnel.publicKey()
		if err != nil {
			publicKey = "indisponible: " + err.Error()
		}
		endpoint := strings.TrimSpace(state.Tunnel.Endpoint)
		if endpoint == "" {
			endpoint = "non enregistré"
		}
		fmt.Fprintf(&output, "%sSERVEUR WIREGUARD%s\n", cyan, reset)
		fmt.Fprintf(&output, "  Fichier                 %s\n", tunnelConfigPath())
		fmt.Fprintf(&output, "  Adresse                 %s\n", state.Tunnel.Address)
		fmt.Fprintf(&output, "  Port UDP                %d\n", state.Tunnel.ListenPort)
		fmt.Fprintf(&output, "  Endpoint public         %s\n", endpoint)
		fmt.Fprintf(&output, "  Clé publique            %s\n", publicKey)
		fmt.Fprintf(&output, "  Clé privée              %s\n", state.Tunnel.PrivateKey)
		fmt.Fprintf(&output, "  URL du Bridge           http://10.14.0.1:8787\n")
		fmt.Fprintf(&output, "  Appareils autorisés    %d\n", len(state.Tunnel.Peers))
	}
	fmt.Fprintf(&output, "\n%sAUTHENTIFICATION CODEX BRIDGE%s\n", cyan, reset)
	fmt.Fprintf(&output, "  Jeton partagé           %s\n", strings.TrimSpace(sharedToken))
	fmt.Fprintln(&output, "\n[c] Cacher immédiatement et revenir  [p] Configurations des appareils  [q] Quitter")
	fmt.Fprintln(&output, "Ne copiez pas cet écran dans un journal, une capture ou un message non sécurisé.")
	return output.String()
}

func normalizedDashboardWidth(width int) int {
	if width < 72 {
		return 72
	}
	if width > 140 {
		return 140
	}
	return width
}

func renderDashboardHeader(output *strings.Builder, width int, title string, now time.Time) {
	line := strings.Repeat("─", width-2)
	fmt.Fprintf(output, "┌%s┐\n", line)
	fmt.Fprintf(output, "│ %-*s │\n", width-4, "CODEX BRIDGE · "+title+"  "+now.Format("02/01/2006 15:04:05"))
	fmt.Fprintf(output, "└%s┘\n\n", line)
}

func readDashboardTunnelConfig() (*tunnelConfig, string) {
	content, err := os.ReadFile(tunnelConfigPath())
	if err != nil {
		return nil, err.Error()
	}
	var config tunnelConfig
	if err := json.Unmarshal(content, &config); err != nil {
		return nil, err.Error()
	}
	if err := validateTunnelConfig(config); err != nil {
		return nil, err.Error()
	}
	return &config, ""
}

func recentDashboardLogs(path string, count int) []string {
	if path == "" || count <= 0 {
		return nil
	}
	file, err := os.Open(filepath.Clean(path))
	if err != nil {
		return nil
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil {
		return nil
	}
	const maximumTailBytes = 64 * 1024
	offset := info.Size() - maximumTailBytes
	if offset < 0 {
		offset = 0
	}
	if _, err := file.Seek(offset, io.SeekStart); err != nil {
		return nil
	}
	content, err := io.ReadAll(io.LimitReader(file, maximumTailBytes))
	if err != nil {
		return nil
	}
	if offset > 0 {
		if firstNewline := bytes.IndexByte(content, '\n'); firstNewline >= 0 {
			content = content[firstNewline+1:]
		}
	}
	lines := strings.Split(strings.TrimSpace(string(content)), "\n")
	if len(lines) > count {
		lines = lines[len(lines)-count:]
	}
	for index := range lines {
		lines[index] = oneLine(lines[index])
	}
	return lines
}

func dashboardWidth() int {
	if columns, err := strconv.Atoi(strings.TrimSpace(os.Getenv("COLUMNS"))); err == nil && columns > 0 {
		return columns
	}
	return nativeDashboardWidth()
}

func openDashboardWindow() error {
	launcher := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_DASHBOARD_COMMAND"))
	if launcher == "" {
		return errors.New("lanceur du dashboard introuvable; utilisez codex-bridge dashboard")
	}
	switch runtime.GOOS {
	case "darwin":
		windowLauncher := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_DASHBOARD_WINDOW_FILE"))
		if windowLauncher == "" {
			return errors.New("lanceur .command du dashboard introuvable; relancez l’installation")
		}
		output, err := exec.Command("open", "-na", "Terminal.app", windowLauncher).CombinedOutput()
		if err != nil {
			detail := strings.TrimSpace(string(output))
			if detail == "" {
				detail = err.Error()
			}
			return fmt.Errorf("ouvrir le dashboard dans Terminal: %s", detail)
		}
		return nil
	case "linux":
		candidates := [][]string{
			{"x-terminal-emulator", "-e", launcher, "dashboard"},
			{"gnome-terminal", "--", launcher, "dashboard"},
			{"konsole", "-e", launcher, "dashboard"},
		}
		for _, candidate := range candidates {
			path, err := exec.LookPath(candidate[0])
			if err != nil {
				continue
			}
			command := exec.Command(path, candidate[1:]...)
			return command.Start()
		}
		return errors.New("aucun terminal graphique compatible trouvé")
	default:
		return fmt.Errorf("--window n’est pas pris en charge sur %s", runtime.GOOS)
	}
}

func relativeDashboardTime(now, activity time.Time) string {
	if activity.IsZero() {
		return "inconnue"
	}
	delta := now.Sub(activity)
	if delta < 0 || delta < 10*time.Second {
		return "à l’instant"
	}
	if delta < time.Minute {
		return fmt.Sprintf("il y a %ds", int(delta.Seconds()))
	}
	if delta < time.Hour {
		return fmt.Sprintf("il y a %dmin", int(delta.Minutes()))
	}
	if delta < 24*time.Hour {
		return fmt.Sprintf("il y a %dh", int(delta.Hours()))
	}
	return activity.Local().Format("02/01 15:04")
}

func sleepPreventionStatus(status sleepInhibitionStatus) string {
	if !status.PreventSleep {
		return "non (veille autorisée)"
	}
	if status.Active {
		return "oui"
	}
	if !status.Supported {
		return "demandée, système non pris en charge"
	}
	return "demandée mais inactive"
}

func enabledDisabled(enabled bool) string {
	if enabled {
		return "activé"
	}
	return "désactivé"
}

func oneLine(value string) string {
	value = strings.Map(func(character rune) rune {
		if character == '\t' {
			return ' '
		}
		if unicode.IsControl(character) {
			return -1
		}
		return character
	}, value)
	return strings.Join(strings.Fields(value), " ")
}

func truncateDashboard(value string, width int) string {
	if width <= 0 {
		return ""
	}
	runes := []rune(value)
	if len(runes) <= width {
		return value
	}
	if width == 1 {
		return "…"
	}
	return string(runes[:width-1]) + "…"
}
