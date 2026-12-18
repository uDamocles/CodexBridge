package main

import (
	"bytes"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"hash/fnv"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	pushDevicesFile             = "push-devices.json"
	pushCredentialsFile         = "firebase-service-account.json"
	defaultFirebaseTokenURI     = "https://oauth2.googleapis.com/token"
	defaultFirebaseEndpoint     = "https://fcm.googleapis.com/v1/projects/%s/messages:send"
	firebaseMessagingOAuthScope = "https://www.googleapis.com/auth/firebase.messaging"
)

type pushStatus struct {
	Enabled bool   `json:"enabled"`
	Devices int    `json:"devices"`
	Error   string `json:"error,omitempty"`
}

type pushDevice struct {
	Token     string    `json:"token"`
	Platform  string    `json:"platform"`
	DeviceID  string    `json:"deviceId,omitempty"`
	CreatedAt time.Time `json:"createdAt"`
	UpdatedAt time.Time `json:"updatedAt"`
}

type pushDeviceStore struct {
	mu      sync.Mutex
	path    string
	devices map[string]pushDevice
}

func newPushDeviceStore(path string) *pushDeviceStore {
	return &pushDeviceStore{path: path, devices: make(map[string]pushDevice)}
}

func pushDevicesPath() string {
	return filepath.Join(bridgeConfigDirectory(), pushDevicesFile)
}

func pushCredentialsPath() string {
	if configured := strings.TrimSpace(os.Getenv("CODEX_BRIDGE_FIREBASE_CREDENTIALS")); configured != "" {
		return configured
	}
	return filepath.Join(bridgeConfigDirectory(), pushCredentialsFile)
}

func (s *pushDeviceStore) Register(token, platform, deviceID string) error {
	token = strings.TrimSpace(token)
	if len(token) < 20 || len(token) > 4096 || strings.ContainsAny(token, "\r\n\x00") {
		return errors.New("invalid Firebase device token")
	}
	if platform != "android" {
		return errors.New("unsupported push platform")
	}
	deviceID = strings.TrimSpace(deviceID)
	if len(deviceID) < 20 || len(deviceID) > 256 || strings.ContainsAny(deviceID, "\r\n\x00") {
		return errors.New("invalid push device identity")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.loadLocked(); err != nil {
		return err
	}
	now := time.Now().UTC()
	device, exists := s.devices[token]
	if !exists {
		device = pushDevice{Token: token, Platform: platform, CreatedAt: now}
	}
	device.DeviceID = deviceID
	device.UpdatedAt = now
	s.devices[token] = device
	return s.saveLocked()
}

func (s *pushDeviceStore) Remove(token string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.loadLocked(); err != nil {
		return err
	}
	if _, exists := s.devices[token]; !exists {
		return nil
	}
	delete(s.devices, token)
	return s.saveLocked()
}

func (s *pushDeviceStore) RemoveDevice(deviceID string) error {
	deviceID = strings.TrimSpace(deviceID)
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.loadLocked(); err != nil {
		return err
	}
	changed := false
	for token, device := range s.devices {
		if device.DeviceID == deviceID {
			delete(s.devices, token)
			changed = true
		}
	}
	if !changed {
		return nil
	}
	return s.saveLocked()
}

func (s *pushDeviceStore) Tokens() ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.loadLocked(); err != nil {
		return nil, err
	}
	tokens := make([]string, 0, len(s.devices))
	for token := range s.devices {
		tokens = append(tokens, token)
	}
	return tokens, nil
}

func (s *pushDeviceStore) loadLocked() error {
	if s.path == "" {
		return nil
	}
	content, err := os.ReadFile(s.path)
	if errors.Is(err, os.ErrNotExist) {
		s.devices = make(map[string]pushDevice)
		return nil
	}
	if err != nil {
		return fmt.Errorf("read push devices: %w", err)
	}
	var devices []pushDevice
	if err := json.Unmarshal(content, &devices); err != nil {
		return fmt.Errorf("decode push devices: %w", err)
	}
	s.devices = make(map[string]pushDevice, len(devices))
	for _, device := range devices {
		if device.Token != "" {
			s.devices[device.Token] = device
		}
	}
	return nil
}

func (s *pushDeviceStore) saveLocked() error {
	if s.path == "" {
		return errors.New("push device storage is unavailable")
	}
	if err := os.MkdirAll(filepath.Dir(s.path), 0700); err != nil {
		return fmt.Errorf("create push device directory: %w", err)
	}
	devices := make([]pushDevice, 0, len(s.devices))
	for _, device := range s.devices {
		devices = append(devices, device)
	}
	encoded, err := json.MarshalIndent(devices, "", "  ")
	if err != nil {
		return fmt.Errorf("encode push devices: %w", err)
	}
	encoded = append(encoded, '\n')
	temporary := s.path + ".tmp"
	if err := os.WriteFile(temporary, encoded, 0600); err != nil {
		return fmt.Errorf("write push devices: %w", err)
	}
	if err := os.Chmod(temporary, 0600); err != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("protect push devices: %w", err)
	}
	if err := os.Rename(temporary, s.path); err != nil {
		_ = os.Remove(temporary)
		return fmt.Errorf("replace push devices: %w", err)
	}
	return nil
}

type firebaseCredentials struct {
	ProjectID     string `json:"project_id"`
	ClientEmail   string `json:"client_email"`
	PrivateKeyPEM string `json:"private_key"`
	TokenURI      string `json:"token_uri"`
	privateKey    *rsa.PrivateKey
}

func loadFirebaseCredentials(path string) (*firebaseCredentials, error) {
	content, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("read Firebase credentials: %w", err)
	}
	var credentials firebaseCredentials
	if err := json.Unmarshal(content, &credentials); err != nil {
		return nil, fmt.Errorf("decode Firebase credentials: %w", err)
	}
	credentials.ProjectID = strings.TrimSpace(credentials.ProjectID)
	credentials.ClientEmail = strings.TrimSpace(credentials.ClientEmail)
	credentials.TokenURI = strings.TrimSpace(credentials.TokenURI)
	if credentials.TokenURI == "" {
		credentials.TokenURI = defaultFirebaseTokenURI
	}
	if credentials.ProjectID == "" || credentials.ClientEmail == "" || credentials.PrivateKeyPEM == "" {
		return nil, errors.New("Firebase credentials are incomplete")
	}
	block, _ := pem.Decode([]byte(credentials.PrivateKeyPEM))
	if block == nil {
		return nil, errors.New("Firebase private key is not PEM encoded")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err == nil {
		credentials.privateKey, _ = parsed.(*rsa.PrivateKey)
	}
	if credentials.privateKey == nil {
		credentials.privateKey, err = x509.ParsePKCS1PrivateKey(block.Bytes)
	}
	if err != nil || credentials.privateKey == nil {
		return nil, errors.New("Firebase private key is not an RSA private key")
	}
	return &credentials, nil
}

type pushMessage struct {
	Data        map[string]string
	Priority    string
	CollapseKey string
}

type pushManager struct {
	store                *pushDeviceStore
	credentials          *firebaseCredentials
	startupErr           error
	notificationsEnabled func() bool
	httpClient           *http.Client
	endpoint             string
	queue                chan pushMessage

	tokenMu     sync.Mutex
	accessToken string
	tokenExpiry time.Time

	planMu   sync.Mutex
	lastPlan map[string]string
}

func newPushManager(storePath, credentialsPath string, notificationsEnabled func() bool) *pushManager {
	var credentials *firebaseCredentials
	var err error
	if credentialsPath != "" {
		credentials, err = loadFirebaseCredentials(credentialsPath)
	}
	manager := &pushManager{
		store:                newPushDeviceStore(storePath),
		credentials:          credentials,
		startupErr:           err,
		notificationsEnabled: notificationsEnabled,
		httpClient:           &http.Client{Timeout: 12 * time.Second},
		queue:                make(chan pushMessage, 512),
		lastPlan:             make(map[string]string),
	}
	if credentials != nil {
		manager.endpoint = fmt.Sprintf(defaultFirebaseEndpoint, url.PathEscape(credentials.ProjectID))
		go manager.run()
	}
	return manager
}

func (m *pushManager) Enabled() bool {
	return m != nil && m.credentials != nil && m.startupErr == nil
}

func (m *pushManager) Status() pushStatus {
	if m == nil {
		return pushStatus{}
	}
	tokens, err := m.store.Tokens()
	status := pushStatus{Enabled: m.Enabled(), Devices: len(tokens)}
	if m.startupErr != nil {
		status.Error = m.startupErr.Error()
	} else if err != nil {
		status.Error = err.Error()
	}
	return status
}

func (m *pushManager) Register(token, platform, deviceID string) (pushStatus, error) {
	if m == nil {
		return pushStatus{}, errors.New("push service is unavailable")
	}
	if err := m.store.Register(token, platform, deviceID); err != nil {
		return m.Status(), err
	}
	return m.Status(), nil
}

func (m *pushManager) Unregister(token, platform string) (pushStatus, error) {
	if m == nil {
		return pushStatus{}, errors.New("push service is unavailable")
	}
	if platform != "android" {
		return m.Status(), errors.New("unsupported push platform")
	}
	if err := m.store.Remove(strings.TrimSpace(token)); err != nil {
		return m.Status(), err
	}
	return m.Status(), nil
}

// Cancellation messages keep existing phone alerts in sync even while muted.
func (m *pushManager) allows(message pushMessage) bool {
	return message.Data["action"] != "show" || m.notificationsEnabled == nil || m.notificationsEnabled()
}

func (m *pushManager) Enqueue(message pushMessage) {
	if !m.Enabled() || !m.allows(message) {
		return
	}
	if message.Data["type"] == "plan_step_changed" {
		m.planMu.Lock()
		if m.lastPlan[message.CollapseKey] == message.Data["body"] {
			m.planMu.Unlock()
			return
		}
		m.lastPlan[message.CollapseKey] = message.Data["body"]
		m.planMu.Unlock()
	}
	select {
	case m.queue <- message:
	default:
		if message.Data["type"] != "plan_step_changed" {
			log.Printf("Firebase push queue full; keeping critical event %s", message.Data["type"])
			go func() { m.queue <- message }()
		}
	}
}

func (m *pushManager) run() {
	for message := range m.queue {
		tokens, err := m.store.Tokens()
		if err != nil {
			log.Printf("load Firebase push devices: %v", err)
			continue
		}
		for _, token := range tokens {
			if err := m.send(token, message); err != nil {
				log.Printf("send Firebase push: %v", err)
			}
		}
	}
}

func (m *pushManager) send(deviceToken string, message pushMessage) error {
	if !m.allows(message) {
		return nil
	}
	payload := map[string]any{
		"message": map[string]any{
			"token": deviceToken,
			"data":  message.Data,
			"android": map[string]any{
				"priority":     message.Priority,
				"collapse_key": message.CollapseKey,
				"ttl":          "300s",
			},
		},
	}
	body, _ := json.Marshal(payload)
	for attempt := 0; attempt < 2; attempt++ {
		accessToken, err := m.oauthToken()
		if err != nil {
			return err
		}
		request, err := http.NewRequest(http.MethodPost, m.endpoint, bytes.NewReader(body))
		if err != nil {
			return err
		}
		request.Header.Set("Authorization", "Bearer "+accessToken)
		request.Header.Set("Content-Type", "application/json")
		// Recheck after authentication so muting also drops queued alerts.
		if !m.allows(message) {
			return nil
		}
		response, err := m.httpClient.Do(request)
		if err != nil {
			return err
		}
		responseBody, _ := io.ReadAll(io.LimitReader(response.Body, 64*1024))
		_ = response.Body.Close()
		if response.StatusCode >= 200 && response.StatusCode < 300 {
			return nil
		}
		if response.StatusCode == http.StatusUnauthorized && attempt == 0 {
			m.invalidateOAuthToken()
			continue
		}
		text := string(responseBody)
		if strings.Contains(text, "UNREGISTERED") || strings.Contains(text, "registration token is not a valid FCM") {
			if err := m.store.Remove(deviceToken); err != nil {
				log.Printf("remove invalid Firebase token: %v", err)
			}
			return nil
		}
		return fmt.Errorf("FCM returned HTTP %d: %s", response.StatusCode, strings.TrimSpace(text))
	}
	return errors.New("FCM authentication failed")
}

func (m *pushManager) oauthToken() (string, error) {
	m.tokenMu.Lock()
	defer m.tokenMu.Unlock()
	if m.accessToken != "" && time.Until(m.tokenExpiry) > time.Minute {
		return m.accessToken, nil
	}
	now := time.Now().UTC()
	header, _ := json.Marshal(map[string]string{"alg": "RS256", "typ": "JWT"})
	claims, _ := json.Marshal(map[string]any{
		"iss":   m.credentials.ClientEmail,
		"scope": firebaseMessagingOAuthScope,
		"aud":   m.credentials.TokenURI,
		"iat":   now.Unix(),
		"exp":   now.Add(time.Hour).Unix(),
	})
	unsigned := rawURLBase64(header) + "." + rawURLBase64(claims)
	digest := sha256.Sum256([]byte(unsigned))
	signature, err := rsa.SignPKCS1v15(rand.Reader, m.credentials.privateKey, crypto.SHA256, digest[:])
	if err != nil {
		return "", fmt.Errorf("sign Firebase OAuth assertion: %w", err)
	}
	assertion := unsigned + "." + rawURLBase64(signature)
	form := url.Values{
		"grant_type": {"urn:ietf:params:oauth:grant-type:jwt-bearer"},
		"assertion":  {assertion},
	}
	request, err := http.NewRequest(http.MethodPost, m.credentials.TokenURI, strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	response, err := m.httpClient.Do(request)
	if err != nil {
		return "", fmt.Errorf("request Firebase OAuth token: %w", err)
	}
	defer response.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(response.Body, 64*1024))
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return "", fmt.Errorf("Firebase OAuth returned HTTP %d: %s", response.StatusCode, strings.TrimSpace(string(body)))
	}
	var tokenResponse struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &tokenResponse); err != nil || tokenResponse.AccessToken == "" {
		return "", errors.New("Firebase OAuth response did not contain an access token")
	}
	if tokenResponse.ExpiresIn <= 0 {
		tokenResponse.ExpiresIn = 3600
	}
	m.accessToken = tokenResponse.AccessToken
	m.tokenExpiry = now.Add(time.Duration(tokenResponse.ExpiresIn) * time.Second)
	return m.accessToken, nil
}

func (m *pushManager) invalidateOAuthToken() {
	m.tokenMu.Lock()
	m.accessToken = ""
	m.tokenExpiry = time.Time{}
	m.tokenMu.Unlock()
}

func rawURLBase64(value []byte) string {
	return base64.RawURLEncoding.EncodeToString(value)
}

func pushNotificationID(parts ...string) int {
	hash := fnv.New32a()
	_, _ = hash.Write([]byte(strings.Join(parts, ":")))
	return int(hash.Sum32() & 0x7fffffff)
}

func pushMessagesForEvent(session *brokerSession, event bridgeEvent) []pushMessage {
	if session == nil {
		return nil
	}
	name := strings.TrimSpace(session.displayName)
	if name == "" {
		name = strings.TrimSpace(session.cfg.ProjectName)
	}
	if name == "" {
		name = "Conversation Codex"
	}
	base := map[string]string{
		"sessionId": event.SessionID,
		"projectId": session.cfg.ProjectID,
	}
	message := func(kind, action string, id int, title, body, priority string) pushMessage {
		data := make(map[string]string, len(base)+6)
		for key, value := range base {
			data[key] = value
		}
		data["type"] = kind
		data["action"] = action
		data["notificationId"] = strconv.Itoa(id)
		if title != "" {
			data["title"] = title
		}
		if body != "" {
			data["body"] = body
		}
		return pushMessage{Data: data, Priority: priority, CollapseKey: kind + "-" + event.SessionID}
	}
	switch {
	case event.Kind == "approval":
		var pending approval
		if json.Unmarshal(event.Data, &pending) != nil || pending.ID == "" {
			return nil
		}
		return []pushMessage{message(
			"approval_requested", "show",
			pushNotificationID("approval", event.SessionID, pending.ID),
			name+" demande votre attention",
			"Ouvrez Codex Bridge pour examiner la demande.", "HIGH",
		)}
	case event.Kind == "approval_resolved" && event.Text != "":
		return []pushMessage{message(
			"approval_resolved", "cancel",
			pushNotificationID("approval", event.SessionID, event.Text),
			"", "", "NORMAL",
		)}
	case event.Kind == "turn_started":
		return []pushMessage{message("turn_started", "cancel_turn", 0, "", "", "NORMAL")}
	case event.Kind == "turn_completed" && event.PlanID != "":
		return []pushMessage{message("plan_ready", "show", pushNotificationID("completion", event.SessionID),
			name+" · plan à valider", "Consultez le plan proposé avant de lancer sa mise en œuvre.", "HIGH")}
	case event.Kind == "turn_completed":
		return []pushMessage{message(
			"turn_completed", "show",
			pushNotificationID("completion", event.SessionID),
			name+" a terminé",
			"La tâche Codex est terminée. Ouvrez l’application pour le résultat.", "HIGH",
		)}
	case event.Method == "turn/plan/updated":
		body := currentPlanStep(event.Data)
		if body == "" {
			return []pushMessage{message(
				"plan_step_changed", "cancel",
				pushNotificationID("plan", event.SessionID),
				"", "", "NORMAL",
			)}
		}
		return []pushMessage{message(
			"plan_step_changed", "show",
			pushNotificationID("plan", event.SessionID),
			name+" · plan en cours", body, "NORMAL",
		)}
	}
	return nil
}

func currentPlanStep(data json.RawMessage) string {
	params := decodeObject(data)
	rawPlan, ok := params["plan"].([]any)
	if !ok || len(rawPlan) == 0 {
		return ""
	}
	completed := 0
	current := ""
	for _, raw := range rawPlan {
		step, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		status := stringValue(step, "status")
		if status == "completed" {
			completed++
		}
		if status == "in_progress" || status == "inProgress" {
			current = strings.TrimSpace(stringValue(step, "step"))
		}
	}
	if current == "" {
		return ""
	}
	return fmt.Sprintf("Étape %d/%d · %s", completed+1, len(rawPlan), current)
}
