package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"
)

const maxEvents = 1000

type hub struct {
	promptMu           sync.Mutex
	collaborationMode  string
	candidatePlanID    string
	planID             string
	implementationTurn string

	turnStartedAt    time.Time
	model            string
	reasoningEffort  string
	mu               sync.RWMutex
	projectID        string
	projectName      string
	projectDirectory string
	connected        bool
	threadID         string
	turnID           string
	turnInProgress   bool
	turnStateKnown   bool
	sequence         int64
	events           []bridgeEvent
	approvals        map[string]approval
	approvalByRPCID  map[string]string
	resolvedRPCIDs   map[string]struct{}
	subscribers      map[chan bridgeEvent]struct{}
	onPublish        func(bridgeEvent)
}

func newHub(cfg config) *hub {
	return &hub{
		projectID:        cfg.ProjectID,
		projectName:      cfg.ProjectName,
		projectDirectory: cfg.ProjectDirectory,
		approvals:        make(map[string]approval),
		approvalByRPCID:  make(map[string]string),
		resolvedRPCIDs:   make(map[string]struct{}),
		subscribers:      make(map[chan bridgeEvent]struct{}),
	}
}

func (h *hub) configureProject(cfg config) {
	h.mu.Lock()
	h.projectID = cfg.ProjectID
	h.projectName = cfg.ProjectName
	h.projectDirectory = cfg.ProjectDirectory
	h.mu.Unlock()
}

func (h *hub) setConnected(value bool) {
	h.mu.Lock()
	if h.connected == value {
		h.mu.Unlock()
		return
	}
	h.connected = value
	h.mu.Unlock()
	h.publish(bridgeEvent{Kind: "connection", Text: fmt.Sprintf("connected=%t", value)})
}

// restoreConversationState rehydrates the broker after it restarts while the
// IntelliJ-side proxy is still alive. The next real Codex event remains the
// authority and will overwrite these values normally.
func (h *hub) restoreConversationState(threadID, turnID string, inProgress bool) {
	h.mu.Lock()
	h.threadID = threadID
	h.turnStateKnown = true
	if !inProgress || h.turnID != turnID {
		h.turnStartedAt = time.Time{}
	}
	h.turnID = turnID
	h.turnInProgress = inProgress
	h.mu.Unlock()
}

func (h *hub) restoreApprovals(values []registeredApproval) {
	h.mu.Lock()
	approvals := make(map[string]approval, len(values))
	byRPCID := make(map[string]string, len(values))
	for _, registered := range values {
		pending := registered.Value
		pending.RPCID = append(json.RawMessage(nil), registered.RPCID...)
		if pending.ID == "" || len(pending.RPCID) == 0 {
			continue
		}
		approvals[pending.ID] = pending
		byRPCID[rawKeyFromJSON(pending.RPCID)] = pending.ID
	}
	h.approvals = approvals
	h.approvalByRPCID = byRPCID
	h.mu.Unlock()
}

func (h *hub) publish(event bridgeEvent) bridgeEvent {
	h.mu.Lock()
	h.sequence++
	event.Sequence = h.sequence
	if !event.Replayed || event.At.IsZero() {
		event.At = time.Now().UTC()
	}
	h.events = append(h.events, event)
	if len(h.events) > maxEvents {
		h.events = append([]bridgeEvent(nil), h.events[len(h.events)-maxEvents:]...)
	}
	for subscriber := range h.subscribers {
		select {
		case subscriber <- event:
		default:
		}
	}
	publisher := h.onPublish
	h.mu.Unlock()
	if publisher != nil {
		publisher(event)
	}
	return event
}

func (h *hub) setPublisher(publisher func(bridgeEvent)) {
	h.mu.Lock()
	h.onPublish = publisher
	h.mu.Unlock()
}

func (h *hub) subscribe(since int64) (<-chan bridgeEvent, func()) {
	h.mu.Lock()
	backlog := 0
	for _, event := range h.events {
		if event.Sequence > since {
			backlog++
		}
	}
	channel := make(chan bridgeEvent, backlog+128)
	for _, event := range h.events {
		if event.Sequence > since {
			channel <- event
		}
	}
	h.subscribers[channel] = struct{}{}
	h.mu.Unlock()
	return channel, func() {
		h.mu.Lock()
		if _, exists := h.subscribers[channel]; exists {
			delete(h.subscribers, channel)
			close(channel)
		}
		h.mu.Unlock()
	}
}

func (h *hub) snapshot(since int64) projectSnapshot {
	h.mu.RLock()
	defer h.mu.RUnlock()

	events := make([]bridgeEvent, 0, len(h.events))
	for _, event := range h.events {
		if event.Sequence > since {
			events = append(events, event)
		}
	}
	approvals := make([]approval, 0, len(h.approvals))
	for _, pending := range h.approvals {
		approvals = append(approvals, pending)
	}
	sort.Slice(approvals, func(i, j int) bool { return approvals[i].CreatedAt.Before(approvals[j].CreatedAt) })
	var turnStartedAt *time.Time
	if h.turnInProgress && !h.turnStartedAt.IsZero() {
		value := h.turnStartedAt
		turnStartedAt = &value
	}
	return projectSnapshot{
		CollaborationMode: h.collaborationMode, PlanID: h.planID, ImplementationTurn: h.implementationTurn,
		TurnStartedAt: turnStartedAt,
		Model:         h.model, ReasoningEffort: h.reasoningEffort,
		ProjectID:        h.projectID,
		ProjectName:      h.projectName,
		ProjectDirectory: h.projectDirectory,
		Connected:        h.connected,
		ThreadID:         h.threadID,
		TurnID:           h.turnID,
		TurnInProgress:   h.turnInProgress,
		LastSequence:     h.sequence,
		Approvals:        approvals,
		Events:           events,
	}
}

// Model metadata comes from the effective loaded-thread configuration, never
// from the bridge's own defaults or a model name parsed out of terminal text.
func (h *hub) setModel(model, effort string) {
	model, effort = strings.TrimSpace(model), strings.TrimSpace(effort)
	if model == "" {
		return
	}
	h.mu.Lock()
	if h.model == model && h.reasoningEffort == effort {
		h.mu.Unlock()
		return
	}
	h.model, h.reasoningEffort = model, effort
	h.mu.Unlock()
	h.publish(bridgeEvent{Kind: "session_metadata", Data: mustJSON(map[string]any{"model": model, "reasoningEffort": effort})})
}

// Publish only the public mode. Native thread settings can include private
// developer instructions and must never be forwarded to the client verbatim.
func (h *hub) setCollaborationMode(mode, implementationTurn string) {
	if mode != "plan" && mode != "default" {
		return
	}
	h.mu.Lock()
	if h.collaborationMode == mode && implementationTurn == "" {
		h.mu.Unlock()
		return
	}
	h.collaborationMode = mode
	if implementationTurn != "" {
		h.implementationTurn = implementationTurn
	}
	data := mustJSON(map[string]string{"mode": mode, "implementationTurn": h.implementationTurn})
	h.mu.Unlock()
	h.publish(bridgeEvent{Kind: "collaboration", Data: data})
}

func (h *hub) modeSettings(mode string) (map[string]any, error) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	if (mode != "plan" && mode != "default") || h.collaborationMode == "" || h.model == "" {
		return nil, fmt.Errorf("mode Codex indisponible")
	}
	if h.turnInProgress || len(h.approvals) > 0 {
		return nil, fmt.Errorf("un tour Codex est déjà en cours")
	}
	var effort any
	if h.reasoningEffort != "" {
		effort = h.reasoningEffort
	}
	return map[string]any{"mode": mode, "settings": map[string]any{
		"model": h.model, "reasoning_effort": effort, "developer_instructions": nil,
	}}, nil
}

func (h *hub) proposedPlan(id string) string {
	h.mu.RLock()
	defer h.mu.RUnlock()
	if id == "" || id != h.planID || h.turnInProgress {
		return ""
	}
	for i := len(h.events) - 1; i >= 0; i-- {
		event := h.events[i]
		if event.Method == "item/completed" && event.TurnID == h.turnID && event.ItemID == id {
			item, _ := decodeObject(event.Data)["item"].(map[string]any)
			if item["type"] == "plan" {
				return strings.TrimSpace(stringValue(item, "text"))
			}
		}
	}
	return ""
}

func (h *hub) recordServerMessage(envelope rpcEnvelope) {
	params := decodeObject(envelope.Params)
	if envelope.Method == "thread/settings/updated" {
		settings, _ := params["threadSettings"].(map[string]any)
		collaboration, _ := settings["collaborationMode"].(map[string]any)
		h.setModel(stringValue(settings, "model"), stringValue(settings, "effort"))
		h.setCollaborationMode(stringValue(collaboration, "mode"), "")
		return
	}
	threadID := stringValue(params, "threadId")
	turnID := stringValue(params, "turnId")
	itemID := stringValue(params, "itemId")
	if itemID == "" {
		if item, ok := params["item"].(map[string]any); ok {
			itemID = stringValue(item, "id")
		}
	}

	if envelope.Method == "turn/started" || envelope.Method == "turn/completed" {
		if turn, ok := params["turn"].(map[string]any); ok {
			turnID = stringValue(turn, "id")
		}
	}

	var planID string
	var resolved approval
	var didResolve bool
	h.mu.Lock()
	if threadID != "" {
		h.threadID = threadID
	}
	switch envelope.Method {
	case "turn/started":
		h.planID, h.candidatePlanID = "", ""
		h.turnStateKnown = true
		h.turnID = turnID
		h.turnInProgress = true
		h.turnStartedAt = time.Now().UTC()
		if turn, ok := params["turn"].(map[string]any); ok {
			if stamp, ok := turn["startedAt"].(float64); ok && stamp > 0 {
				h.turnStartedAt = time.Unix(int64(stamp), 0).UTC()
			}
		}
	case "turn/completed":
		if h.turnInProgress && turnID != "" && h.turnID != "" && turnID != h.turnID {
			break
		}
		h.turnStateKnown = true
		if turnID != "" {
			h.turnID = turnID
		}
		h.turnInProgress = false
		h.turnStartedAt = time.Time{}
		if turn, _ := params["turn"].(map[string]any); turn["status"] == "completed" && h.candidatePlanID != "" {
			planID = h.candidatePlanID
			h.planID = planID
		}
		h.candidatePlanID = ""
	case "thread/started":
		if thread, ok := params["thread"].(map[string]any); ok {
			h.threadID = stringValue(thread, "id")
		}
	case "serverRequest/resolved":
		resolved, didResolve = h.resolveByRPCIDLocked(rawKey(params["requestId"]))
	default:
		if envelope.Method == "item/completed" && turnID != "" && (h.turnID == turnID || h.turnID == "") {
			item, _ := params["item"].(map[string]any)
			if item["type"] == "plan" && strings.TrimSpace(stringValue(item, "text")) != "" {
				h.candidatePlanID = itemID
			}
		}
		// Old proxies may reconnect mid-turn without a state snapshot. Only
		// infer activity then: background commands can stream across turns.
		if !h.turnStateKnown && h.turnID == "" && turnID != "" && isTurnActivityMethod(envelope.Method) {
			h.turnID = turnID
			h.turnInProgress = true
		}
	}
	h.mu.Unlock()
	if didResolve {
		h.publish(approvalResolvedEvent(resolved, envelope.Params))
		return
	}

	if isApprovalMethod(envelope.Method) && len(envelope.ID) > 0 {
		h.addApproval(envelope, params)
		return
	}

	kind, text := classifyEvent(envelope.Method, params)
	h.publish(bridgeEvent{
		Kind:     kind,
		PlanID:   planID,
		Method:   envelope.Method,
		ThreadID: threadID,
		TurnID:   turnID,
		ItemID:   itemID,
		Text:     text,
		Data:     envelope.Params,
	})
}

func isTurnActivityMethod(method string) bool {
	return strings.HasPrefix(method, "item/") ||
		strings.HasPrefix(method, "tool/") ||
		strings.HasPrefix(method, "turn/plan/")
}

func (h *hub) addApproval(envelope rpcEnvelope, params map[string]any) {
	rpcKey := rawKeyFromJSON(envelope.ID)
	created := time.Now().UTC()
	pending := approval{
		ID:               fmt.Sprintf("approval-%d", created.UnixNano()),
		Method:           envelope.Method,
		ThreadID:         stringValue(params, "threadId"),
		TurnID:           stringValue(params, "turnId"),
		ItemID:           stringValue(params, "itemId"),
		Reason:           stringValue(params, "reason"),
		Command:          commandValue(params["command"]),
		WorkingDirectory: stringValue(params, "cwd"),
		GrantRoot:        stringValue(params, "grantRoot"),
		CreatedAt:        created,
		RPCID:            append(json.RawMessage(nil), envelope.ID...),
	}
	pending.FileChanges = fileChangesFromValue(params["changes"])
	if len(pending.FileChanges) == 0 && pending.ItemID != "" {
		pending.FileChanges = h.fileChangesForItem(pending.ItemID)
	}
	if decisions, ok := params["availableDecisions"].([]any); ok {
		for _, decision := range decisions {
			if value, ok := decision.(string); ok {
				pending.AvailableDecisions = append(pending.AvailableDecisions, value)
			}
		}
	}
	if value, ok := params["questions"]; ok {
		pending.Questions, _ = json.Marshal(value)
	}
	if value, ok := params["permissions"]; ok {
		pending.Permissions, _ = json.Marshal(value)
	} else if value, ok := params["requestedPermissions"]; ok {
		pending.Permissions, _ = json.Marshal(value)
	}

	h.mu.Lock()
	h.approvals[pending.ID] = pending
	h.approvalByRPCID[rpcKey] = pending.ID
	h.mu.Unlock()
	data, _ := json.Marshal(pending)
	h.publish(bridgeEvent{
		Kind:     "approval",
		Method:   pending.Method,
		ThreadID: pending.ThreadID,
		TurnID:   pending.TurnID,
		ItemID:   pending.ItemID,
		Text:     pending.Reason,
		Data:     data,
	})
}

func (h *hub) fileChangesForItem(itemID string) []fileChange {
	h.mu.RLock()
	defer h.mu.RUnlock()
	for index := len(h.events) - 1; index >= 0; index-- {
		params := decodeObject(h.events[index].Data)
		if stringValue(params, "itemId") == itemID {
			if changes := fileChangesFromValue(params["changes"]); len(changes) > 0 {
				return changes
			}
		}
		item, ok := params["item"].(map[string]any)
		if !ok || stringValue(item, "id") != itemID {
			continue
		}
		if changes := fileChangesFromValue(item["changes"]); len(changes) > 0 {
			return changes
		}
	}
	return nil
}

func fileChangesFromValue(value any) []fileChange {
	rawChanges, ok := value.([]any)
	if !ok {
		return nil
	}
	changes := make([]fileChange, 0, len(rawChanges))
	for _, raw := range rawChanges {
		item, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		change := fileChange{
			Path: stringValue(item, "path"),
			Kind: stringValue(item, "kind"),
			Diff: stringValue(item, "diff"),
		}
		if change.Path != "" || change.Diff != "" {
			changes = append(changes, change)
		}
	}
	return changes
}

func (h *hub) takeApproval(id string) (approval, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	pending, ok := h.approvals[id]
	if !ok {
		return approval{}, false
	}
	delete(h.approvals, id)
	rpcKey := rawKeyFromJSON(pending.RPCID)
	delete(h.approvalByRPCID, rpcKey)
	h.resolvedRPCIDs[rpcKey] = struct{}{}
	return pending, true
}

func (h *hub) restoreApproval(pending approval) {
	h.mu.Lock()
	defer h.mu.Unlock()
	rpcKey := rawKeyFromJSON(pending.RPCID)
	delete(h.resolvedRPCIDs, rpcKey)
	h.approvals[pending.ID] = pending
	h.approvalByRPCID[rpcKey] = pending.ID
}

func (h *hub) getApproval(id string) (approval, bool) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	pending, ok := h.approvals[id]
	return pending, ok
}

func (h *hub) shouldDropClientResponse(id json.RawMessage) bool {
	key := rawKeyFromJSON(id)
	h.mu.Lock()
	defer h.mu.Unlock()
	if _, exists := h.resolvedRPCIDs[key]; exists {
		delete(h.resolvedRPCIDs, key)
		return true
	}
	return false
}

func (h *hub) resolveByRPCIDLocked(key string) (approval, bool) {
	if id, ok := h.approvalByRPCID[key]; ok {
		pending := h.approvals[id]
		delete(h.approvalByRPCID, key)
		delete(h.approvals, id)
		return pending, true
	}
	return approval{}, false
}

// recordClientResponse mirrors an approval answered by the local IntelliJ
// client into the event stream. Codex accepts that response directly, so this
// is the only place where the phone can learn that the request is no longer
// pending.
func (h *hub) recordClientResponse(envelope rpcEnvelope) (rpcEnvelope, bool) {
	h.mu.Lock()
	pending, ok := h.resolveByRPCIDLocked(rawKeyFromJSON(envelope.ID))
	h.mu.Unlock()
	if !ok {
		return rpcEnvelope{}, false
	}

	data := envelope.Result
	if len(data) == 0 {
		data = envelope.Error
	}
	h.publish(approvalResolvedEvent(pending, data))
	params := mustJSON(map[string]any{
		"requestId": json.RawMessage(pending.RPCID),
		"threadId":  pending.ThreadID,
		"turnId":    pending.TurnID,
		"itemId":    pending.ItemID,
	})
	return rpcEnvelope{Method: "serverRequest/resolved", Params: params}, true
}

func approvalResolvedEvent(pending approval, data json.RawMessage) bridgeEvent {
	return bridgeEvent{
		Kind:     "approval_resolved",
		Method:   pending.Method,
		ThreadID: pending.ThreadID,
		TurnID:   pending.TurnID,
		ItemID:   pending.ItemID,
		Text:     pending.ID,
		Data:     data,
	}
}

func (h *hub) activeTurn() (threadID, turnID string, inProgress bool) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.threadID, h.turnID, h.turnInProgress
}

func isApprovalMethod(method string) bool {
	return method == "item/commandExecution/requestApproval" ||
		method == "item/fileChange/requestApproval" ||
		method == "item/tool/requestUserInput" ||
		method == "tool/requestUserInput" ||
		method == "item/permissions/requestApproval"
}

func classifyEvent(method string, params map[string]any) (string, string) {
	switch method {
	case "item/agentMessage/delta":
		return "message_delta", stringValue(params, "delta")
	case "item/reasoning/summaryTextDelta", "item/plan/delta", "item/commandExecution/outputDelta":
		return "activity", stringValue(params, "delta")
	case "turn/started":
		return "turn_started", "Codex a commencé à travailler"
	case "turn/completed":
		status := "Codex a terminé ce tour"
		if turn, ok := params["turn"].(map[string]any); ok {
			if value := stringValue(turn, "status"); value != "" && value != "completed" {
				status += " (" + value + ")"
			}
		}
		return "turn_completed", status
	case "error":
		return "error", nestedString(params, "error", "message")
	case "warning":
		return "warning", stringValue(params, "message")
	case "item/started", "item/completed":
		if item, ok := params["item"].(map[string]any); ok {
			return "item", itemEventText(item)
		}
	}
	return "event", ""
}

func itemEventText(item map[string]any) string {
	for _, key := range []string{"text", "query", "path", "prompt", "command"} {
		if value := commandValue(item[key]); value != "" {
			return value
		}
	}
	if changes, ok := item["changes"].([]any); ok && len(changes) > 0 {
		return fmt.Sprintf("%d fichier(s) concerné(s)", len(changes))
	}
	if tool := stringValue(item, "tool"); tool != "" {
		if server := stringValue(item, "server"); server != "" {
			return server + " · " + tool
		}
		return tool
	}
	if itemType := stringValue(item, "type"); itemType != "" {
		return "Détails disponibles dans l’activité « " + itemType + " »"
	}
	return "Activité Codex"
}

func decodeObject(raw json.RawMessage) map[string]any {
	var object map[string]any
	_ = json.Unmarshal(raw, &object)
	if object == nil {
		return map[string]any{}
	}
	return object
}

func stringValue(object map[string]any, key string) string {
	value, _ := object[key].(string)
	return value
}

func nestedString(object map[string]any, first, second string) string {
	value, _ := object[first].(map[string]any)
	return stringValue(value, second)
}

func commandValue(value any) string {
	switch typed := value.(type) {
	case string:
		return typed
	case []any:
		parts := make([]string, 0, len(typed))
		for _, part := range typed {
			if text, ok := part.(string); ok {
				parts = append(parts, text)
			}
		}
		return strings.Join(parts, " ")
	default:
		return ""
	}
}

func rawKey(value any) string {
	encoded, _ := json.Marshal(value)
	return string(encoded)
}

func rawKeyFromJSON(value json.RawMessage) string {
	return strings.TrimSpace(string(value))
}
