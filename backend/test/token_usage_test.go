package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestWeeklyLimitSelection(t *testing.T) {
	now := time.Unix(1800000000, 0)
	week := `{"windowDurationMins":10080,"usedPercent":27,"resetsAt":1800030000}`
	short := `{"windowDurationMins":300,"usedPercent":4,"resetsAt":1800000030}`
	for _, tc := range []struct {
		name, raw string
		want      int
	}{
		{"weekly only", `{"rateLimits":{"limitId":"codex","primary":` + week + `}}`, 73},
		{"weekly secondary", `{"rateLimits":{"primary":` + short + `,"secondary":` + week + `}}`, 73},
		{"codex bucket", `{"rateLimits":{"primary":` + short + `},"rateLimitsByLimitId":{"codex":{"secondary":` + week + `}}}`, 73},
		{"exhausted", `{"rateLimits":{"primary":` + strings.Replace(week, ":27", ":100", 1) + `}}`, 0},
		{"fresh", `{"rateLimits":{"primary":` + strings.Replace(week, ":27", ":0", 1) + `}}`, 100},
		{"different quota", `{"rateLimits":{"limitId":"review","primary":` + week + `}}`, -1},
		{"short only", `{"rateLimits":{"primary":` + short + `}}`, -1},
		{"expired", `{"rateLimits":{"primary":` + strings.Replace(week, "1800030000", "1800000000", 1) + `}}`, -1},
		{"no percent", `{"rateLimits":{"primary":` + strings.Replace(week, ":27", ":null", 1) + `}}`, -1},
		{"invalid", `{"rateLimits":{"primary":` + strings.Replace(week, ":27", ":101", 1) + `}}`, -1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			value, ok := parseWeeklyLimit(json.RawMessage(tc.raw), now)
			if ok != (tc.want >= 0) || ok && (value.RemainingPercent != tc.want || value.ResetsAt.Unix() != 1800030000) {
				t.Fatalf("unexpected result %+v %v", value, ok)
			}
		})
	}
}

func TestWeeklyLimitNotifications(t *testing.T) {
	r := newBrokerRegistry()
	c := &consoleConnection{registry: r}
	ch, cancel := r.subscribe(0)
	defer cancel()
	event := rpcEnvelope{Method: "account/rateLimits/updated", Params: json.RawMessage(fmt.Sprintf(`{"accountId":"private","rateLimits":{"limitId":"codex","primary":{"windowDurationMins":10080,"usedPercent":27,"resetsAt":%d}}}`, time.Now().Add(time.Hour).Unix()))}
	c.updateWeeklyLimit(event)
	c.updateWeeklyLimit(event)
	c.updateWeeklyLimit(rpcEnvelope{Method: event.Method, Params: json.RawMessage(`{"rateLimits":{"limitId":"other"}}`)})
	var stale uint64
	c.setWeeklyLimit(weeklyLimit{}, &stale)
	if limit := c.weekly.snapshot(); limit == nil || limit.RemainingPercent != 73 {
		t.Fatalf("unexpected snapshot: %+v", limit)
	}
	select {
	case ev := <-ch:
		if ev.Kind != "weekly_limit" || ev.SessionID != "" || strings.Contains(string(ev.Data), "private") || !strings.Contains(string(ev.Data), `"remainingPercent":73`) {
			t.Fatal(ev)
		}
	default:
		t.Fatal("missing quota event")
	}
	c.updateWeeklyLimit(rpcEnvelope{Method: "account/updated"})
	if c.weekly.snapshot() != nil {
		t.Fatal("quota persisted across account change")
	}
	select {
	case ev := <-ch:
		if string(ev.Data) != "{}" {
			t.Fatal(ev)
		}
	default:
		t.Fatal("missing clear event")
	}
}

func TestWeeklyReserve(t *testing.T) {
	b := &brokerServer{registry: newBrokerRegistry()}
	path := filepath.Join(t.TempDir(), "weekly-reserve.json")
	b.reserve.load(path)
	check := func(code int) {
		t.Helper()
		w := httptest.NewRecorder()
		allowed := b.allowWeeklyPrompt(context.Background(), w)
		if allowed != (code == 200) || w.Code != code {
			t.Fatalf("expected %d, got %d", code, w.Code)
		}
	}
	save := func(body string, code int) {
		t.Helper()
		w := httptest.NewRecorder()
		b.saveWeeklyReserve(w, nil, []byte(body))
		if w.Code != code {
			t.Fatal(w.Code)
		}
	}
	check(200)
	save(`{"percent":20}`, 200)
	for _, bad := range []string{`{"percent":101}`, `{"percent":-1}`, `{"percent":1.5}`, `{}`, `{"percent":null}`} {
		save(bad, 400)
	}
	var restored weeklyReserve
	restored.load(path)
	if restored.percent() != 20 {
		t.Fatal("reserve lost after restart")
	}
	check(503)
	c := &consoleConnection{registry: b.registry}
	b.registry.console = c
	for _, tc := range []struct{ remaining, code int }{{21, 200}, {20, 429}, {19, 429}, {0, 429}, {100, 200}} {
		c.setWeeklyLimit(weeklyLimit{tc.remaining, time.Now().Add(time.Hour)}, nil)
		check(tc.code)
	}
	save(`{"percent":0}`, 200)
	b.registry.console = nil
	check(200)
}
