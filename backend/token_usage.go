package main

import (
	"context"
	"encoding/json"
	"net/http"
	"os"
	"sync"
	"time"
)

// Only expose the Codex weekly window. Account IDs, plan details and credit
// balances are deliberately not part of Bridge snapshots or events.
type weeklyLimit struct {
	RemainingPercent int       `json:"remainingPercent"`
	ResetsAt         time.Time `json:"resetsAt"`
}

type rateWindow struct {
	UsedPercent *int  `json:"usedPercent"`
	Minutes     int   `json:"windowDurationMins"`
	Reset       int64 `json:"resetsAt"`
}

type rateBucket struct {
	LimitID            string `json:"limitId"`
	Primary, Secondary *rateWindow
}

func parseWeeklyLimit(raw json.RawMessage, now time.Time) (weeklyLimit, bool) {
	var response struct {
		RateLimits          rateBucket
		RateLimitsByLimitID map[string]rateBucket
	}
	if json.Unmarshal(raw, &response) != nil {
		return weeklyLimit{}, false
	}
	bucket, ok := response.RateLimitsByLimitID["codex"]
	if !ok {
		bucket = response.RateLimits
	}
	if bucket.LimitID != "" && bucket.LimitID != "codex" {
		return weeklyLimit{}, false
	}
	// A weekly limit may be primary (the only limit) or secondary to e.g. 5h.
	for _, w := range []*rateWindow{bucket.Primary, bucket.Secondary} {
		if w == nil || w.Minutes != 7*24*60 || w.UsedPercent == nil || *w.UsedPercent < 0 || *w.UsedPercent > 100 || w.Reset <= now.Unix() || w.Reset > now.Add(8*24*time.Hour).Unix() {
			continue
		}
		return weeklyLimit{100 - *w.UsedPercent, time.Unix(w.Reset, 0).UTC()}, true
	}
	return weeklyLimit{}, false
}

// One meter per shared daemon connection, independent of the selected thread.
type weeklyMeter struct {
	mu       sync.Mutex
	value    weeklyLimit
	checked  time.Time
	revision uint64
	refresh  chan struct{}
}

func (m *weeklyMeter) snapshot() *weeklyLimit {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.value.ResetsAt.After(time.Now()) {
		return nil
	}
	copy := m.value
	return &copy
}

func (c *consoleConnection) setWeeklyLimit(value weeklyLimit, expected *uint64) {
	m := &c.weekly
	m.mu.Lock()
	defer m.mu.Unlock()
	// A rolling notification can arrive while a full read is in flight.
	if expected != nil && m.revision != *expected {
		return
	}
	m.revision++
	m.checked = time.Now()
	if m.value == value {
		return
	}
	m.value = value
	var data any = value
	if value.ResetsAt.IsZero() {
		data = struct{}{}
	}
	c.registry.publish("", bridgeEvent{At: time.Now().UTC(), Kind: "weekly_limit", Data: mustJSON(data)})
}

func (c *consoleConnection) updateWeeklyLimit(event rpcEnvelope) {
	switch event.Method {
	case "account/updated":
		c.setWeeklyLimit(weeklyLimit{}, nil)
		select {
		case c.weekly.refresh <- struct{}{}:
		default:
		}
	case "account/rateLimits/updated":
		// Notifications can contain just one unrelated bucket or time window.
		if value, ok := parseWeeklyLimit(event.Params, time.Now()); ok {
			c.setWeeklyLimit(value, nil)
		}
	}
}

func (c *consoleConnection) readWeeklyLimit(ctx context.Context) bool {
	m := &c.weekly
	m.mu.Lock()
	revision := m.revision
	m.mu.Unlock()
	attempt, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	raw, err := c.rpc.call(attempt, "account/rateLimits/read", map[string]bool{"excludeResetCreditDetails": true})
	if err != nil {
		return false
	}
	value, _ := parseWeeklyLimit(raw, time.Now())
	c.setWeeklyLimit(value, &revision)
	return true
}

func (c *consoleConnection) watchWeeklyLimit(ctx context.Context) {
	m := &c.weekly
	for ctx.Err() == nil {
		wait := 5 * time.Minute
		if !c.readWeeklyLimit(ctx) {
			wait = time.Minute
		}
		m.mu.Lock()
		reset := m.value.ResetsAt
		revision := m.revision
		m.mu.Unlock()
		if !reset.IsZero() {
			wait = min(wait, time.Until(reset))
		}
		select {
		case <-ctx.Done():
			return
		case <-c.done:
			return
		case <-m.refresh:
		case <-time.After(wait):
			if !reset.IsZero() && !reset.After(time.Now()) {
				c.setWeeklyLimit(weeklyLimit{}, &revision)
			}
		}
	}
}

// Zero disables the reserve. This is a gate for new Bridge prompts, never an
// instruction to interrupt an active turn or reject an approval response.
type weeklyReserve struct {
	mu      sync.Mutex
	path    string
	minimum int
}

func (r *weeklyReserve) load(path string) {
	r.path = path
	data, err := os.ReadFile(path)
	var percent int
	if err == nil && json.Unmarshal(data, &percent) == nil && percent >= 0 && percent <= 100 {
		r.minimum = percent
	}
}
func (r *weeklyReserve) percent() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.minimum
}
func (b *brokerServer) saveWeeklyReserve(w http.ResponseWriter, _ *http.Request, body []byte) {
	var input struct {
		Percent *int `json:"percent"`
	}
	if json.Unmarshal(body, &input) != nil || input.Percent == nil || *input.Percent < 0 || *input.Percent > 100 {
		writeError(w, 400, "expected a percentage from 0 to 100")
		return
	}
	r := &b.reserve
	r.mu.Lock()
	defer r.mu.Unlock()
	if err := saveProjectPreference(r.path, *input.Percent); err != nil {
		writeError(w, 500, "save failed")
		return
	}
	r.minimum = *input.Percent
	b.registry.publish("", bridgeEvent{At: time.Now().UTC(), Kind: "weekly_reserve", Data: mustJSON(input)})
	writeJSON(w, 200, input)
}

func (b *brokerServer) allowWeeklyPrompt(ctx context.Context, w http.ResponseWriter) bool {
	minimum := b.reserve.percent()
	if minimum == 0 {
		return true
	}
	b.registry.mu.RLock()
	c := b.registry.console
	b.registry.mu.RUnlock()
	var limit *weeklyLimit
	if c != nil {
		m := &c.weekly
		m.mu.Lock()
		fresh := time.Since(m.checked) < 15*time.Second && m.value.ResetsAt.After(time.Now())
		m.mu.Unlock()
		if fresh || c.readWeeklyLimit(ctx) {
			limit = m.snapshot()
		}
	}
	if limit == nil {
		writeError(w, http.StatusServiceUnavailable, "Quota hebdomadaire indisponible. Envoi suspendu pour préserver la réserve.")
		return false
	}
	if limit.RemainingPercent <= minimum {
		writeError(w, http.StatusTooManyRequests, "Réserve hebdomadaire atteinte. Envoi suspendu jusqu’à la réinitialisation ou à la modification du seuil.")
		return false
	}
	return true
}
