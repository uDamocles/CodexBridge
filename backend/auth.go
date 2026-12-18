package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

const maxClockSkew = 2 * time.Minute

type authenticator struct {
	token  string
	mu     sync.Mutex
	nonces map[string]time.Time
}

func newAuthenticator(token string) *authenticator {
	return &authenticator{token: token, nonces: make(map[string]time.Time)}
}

func (a *authenticator) bearerValid(request *http.Request) bool {
	header := request.Header.Get("Authorization")
	const prefix = "Bearer "
	if !strings.HasPrefix(header, prefix) {
		return false
	}
	provided := []byte(strings.TrimSpace(strings.TrimPrefix(header, prefix)))
	expected := []byte(a.token)
	return len(provided) == len(expected) && subtle.ConstantTimeCompare(provided, expected) == 1
}

func (a *authenticator) verifySigned(request *http.Request, body []byte) error {
	if !a.bearerValid(request) {
		return fmt.Errorf("invalid bearer token")
	}
	timestampText := request.Header.Get("X-Codex-Timestamp")
	nonce := request.Header.Get("X-Codex-Nonce")
	signature := request.Header.Get("X-Codex-Signature")
	if timestampText == "" || nonce == "" || signature == "" {
		return fmt.Errorf("missing signed request headers")
	}
	timestamp, err := strconv.ParseInt(timestampText, 10, 64)
	if err != nil {
		return fmt.Errorf("invalid timestamp")
	}
	requestTime := time.Unix(timestamp, 0)
	if delta := time.Since(requestTime); delta > maxClockSkew || delta < -maxClockSkew {
		return fmt.Errorf("request timestamp outside the allowed window")
	}

	bodyHash := sha256.Sum256(body)
	canonical := strings.Join([]string{
		timestampText,
		nonce,
		request.Method,
		request.URL.Path,
		hex.EncodeToString(bodyHash[:]),
	}, "\n")
	mac := hmac.New(sha256.New, []byte(a.token))
	_, _ = io.WriteString(mac, canonical)
	expected := hex.EncodeToString(mac.Sum(nil))
	provided, err := hex.DecodeString(signature)
	if err != nil {
		return fmt.Errorf("invalid signature")
	}
	expectedBytes, _ := hex.DecodeString(expected)
	if len(provided) != len(expectedBytes) || subtle.ConstantTimeCompare(provided, expectedBytes) != 1 {
		return fmt.Errorf("invalid signature")
	}

	now := time.Now()
	a.mu.Lock()
	defer a.mu.Unlock()
	for seenNonce, expires := range a.nonces {
		if now.After(expires) {
			delete(a.nonces, seenNonce)
		}
	}
	if _, exists := a.nonces[nonce]; exists {
		return fmt.Errorf("nonce was already used")
	}
	a.nonces[nonce] = now.Add(2 * maxClockSkew)
	return nil
}
