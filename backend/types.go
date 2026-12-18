package main

import (
	"encoding/json"
	"time"
)

type rpcEnvelope struct {
	ID     json.RawMessage `json:"id,omitempty"`
	Method string          `json:"method,omitempty"`
	Params json.RawMessage `json:"params,omitempty"`
	Result json.RawMessage `json:"result,omitempty"`
	Error  json.RawMessage `json:"error,omitempty"`
}

type bridgeEvent struct {
	PlanID string `json:"planId,omitempty"`

	viewedImage *viewedImageReference // broker-only, never populated by JSON
	Sequence    int64                 `json:"sequence"`
	SessionID   string                `json:"sessionId,omitempty"`
	At          time.Time             `json:"at"`
	Kind        string                `json:"kind"`
	Method      string                `json:"method,omitempty"`
	ThreadID    string                `json:"threadId,omitempty"`
	TurnID      string                `json:"turnId,omitempty"`
	ItemID      string                `json:"itemId,omitempty"`
	Text        string                `json:"text,omitempty"`
	Data        json.RawMessage       `json:"data,omitempty"`
	Replayed    bool                  `json:"replayed,omitempty"`
}

type sessionSummary struct {
	CollaborationMode  string `json:"collaborationMode,omitempty"`
	PlanID             string `json:"planId,omitempty"`
	ImplementationTurn string `json:"implementationTurn,omitempty"`

	TurnStartedAt    *time.Time `json:"turnStartedAt,omitempty"`
	Model            string     `json:"model,omitempty"`
	ReasoningEffort  string     `json:"reasoningEffort,omitempty"`
	CanOpenTerminal  bool       `json:"canOpenTerminal"`
	Archived         bool       `json:"archived"`
	Favorite         bool       `json:"favorite"`
	SessionID        string     `json:"sessionId"`
	ProjectID        string     `json:"projectId"`
	ProjectName      string     `json:"projectName"`
	ProjectDirectory string     `json:"projectDirectory"`
	Source           string     `json:"source,omitempty"`
	CanPrompt        bool       `json:"canPrompt"`
	CanInterrupt     bool       `json:"canInterrupt"`
	CanApprove       bool       `json:"canApprove"`
	DisplayName      string     `json:"displayName,omitempty"`
	Connected        bool       `json:"connected"`
	ThreadID         string     `json:"threadId,omitempty"`
	TurnID           string     `json:"turnId,omitempty"`
	TurnInProgress   bool       `json:"turnInProgress"`
	PendingApprovals int        `json:"pendingApprovals"`
	Approvals        []approval `json:"approvals"`
	LastActivity     time.Time  `json:"lastActivity"`
}

type brokerSnapshot struct {
	WeeklyReserve          int                   `json:"weeklyReserve"`
	WeeklyLimit            *weeklyLimit          `json:"weeklyLimit,omitempty"`
	CodexUpdate            *codexUpdateStatus    `json:"codexUpdate,omitempty"`
	HistoryVersion         string                `json:"historyVersion,omitempty"`
	CanCreateConversations bool                  `json:"canCreateConversations"`
	InstanceID             string                `json:"instanceId"`
	LastSequence           int64                 `json:"lastSequence"`
	Sessions               []sessionSummary      `json:"sessions"`
	Events                 []bridgeEvent         `json:"events"`
	Settings               sleepInhibitionStatus `json:"settings"`
	Push                   pushStatus            `json:"push"`
}

type approval struct {
	ID                 string          `json:"id"`
	Method             string          `json:"method"`
	ThreadID           string          `json:"threadId,omitempty"`
	TurnID             string          `json:"turnId,omitempty"`
	ItemID             string          `json:"itemId,omitempty"`
	Reason             string          `json:"reason,omitempty"`
	Command            string          `json:"command,omitempty"`
	WorkingDirectory   string          `json:"workingDirectory,omitempty"`
	GrantRoot          string          `json:"grantRoot,omitempty"`
	FileChanges        []fileChange    `json:"fileChanges,omitempty"`
	AvailableDecisions []string        `json:"availableDecisions,omitempty"`
	Questions          json.RawMessage `json:"questions,omitempty"`
	Permissions        json.RawMessage `json:"permissions,omitempty"`
	CreatedAt          time.Time       `json:"createdAt"`
	RPCID              json.RawMessage `json:"-"`
}

type fileChange struct {
	Path string `json:"path"`
	Kind string `json:"kind,omitempty"`
	Diff string `json:"diff,omitempty"`
}

type projectSnapshot struct {
	CollaborationMode  string `json:"collaborationMode,omitempty"`
	PlanID             string `json:"planId,omitempty"`
	ImplementationTurn string `json:"implementationTurn,omitempty"`

	TurnStartedAt    *time.Time    `json:"turnStartedAt,omitempty"`
	Model            string        `json:"model,omitempty"`
	ReasoningEffort  string        `json:"reasoningEffort,omitempty"`
	ProjectID        string        `json:"projectId"`
	ProjectName      string        `json:"projectName"`
	ProjectDirectory string        `json:"projectDirectory"`
	Connected        bool          `json:"connected"`
	ThreadID         string        `json:"threadId,omitempty"`
	TurnID           string        `json:"turnId,omitempty"`
	TurnInProgress   bool          `json:"turnInProgress"`
	LastSequence     int64         `json:"lastSequence"`
	Approvals        []approval    `json:"approvals"`
	Events           []bridgeEvent `json:"events"`
}
