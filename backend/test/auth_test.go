package main

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestAuthenticatorAcceptsOnceAndRejectsReplay(t *testing.T) {
	token := strings.Repeat("a", 32)
	auth := newAuthenticator(token)
	body := []byte(`{"decision":"accept"}`)
	request := makeSignedRequest(token, "nonce-1", body)
	if err := auth.verifySigned(request, body); err != nil {
		t.Fatalf("expected signed request to pass: %v", err)
	}
	replay := makeSignedRequest(token, "nonce-1", body)
	if err := auth.verifySigned(replay, body); err == nil {
		t.Fatal("expected replay to be rejected")
	}
}

func TestAuthenticatorRejectsTamperedBody(t *testing.T) {
	token := strings.Repeat("b", 32)
	auth := newAuthenticator(token)
	request := makeSignedRequest(token, "nonce-2", []byte("original"))
	if err := auth.verifySigned(request, []byte("tampered")); err == nil {
		t.Fatal("expected tampered body to be rejected")
	}
}

func makeSignedRequest(token, nonce string, body []byte) *http.Request {
	return makeSignedRequestForPath(token, nonce, "/api/v1/prompts", body)
}

func makeSignedRequestForPath(token, nonce, path string, body []byte) *http.Request {
	request := httptest.NewRequest("POST", "http://10.14.0.1"+path, bytes.NewReader(body))
	timestamp := strconv.FormatInt(time.Now().Unix(), 10)
	bodyHash := sha256.Sum256(body)
	canonical := strings.Join([]string{timestamp, nonce, "POST", path, hex.EncodeToString(bodyHash[:])}, "\n")
	mac := hmac.New(sha256.New, []byte(token))
	mac.Write([]byte(canonical))
	request.Header.Set("Authorization", "Bearer "+token)
	request.Header.Set("X-Codex-Timestamp", timestamp)
	request.Header.Set("X-Codex-Nonce", nonce)
	request.Header.Set("X-Codex-Signature", hex.EncodeToString(mac.Sum(nil)))
	return request
}
