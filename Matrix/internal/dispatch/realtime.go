package dispatch

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"sync"
	"sync/atomic"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"go.mau.fi/gomuks/pkg/hicli/jsoncmd"
	"maunium.net/go/mautrix/id"
)

const realtimeEventQueueSize = 512

// maxSyncedChatUpserts is the most chats one sync updates one by one. Past
// it, the app gets realtimeSignalChatsChanged instead. Its stream keeps the
// newest 256 changes, so it would drop most of a bigger burst and reload
// anyway.
const maxSyncedChatUpserts = 200

// Payload types the app's realtime stream carries.
const (
	realtimeTypeChatUpserted    = "chat.upserted"
	realtimeTypeChatDeleted     = "chat.deleted"
	realtimeTypeMessageUpserted = "message.upserted"
	realtimeTypeReceiptUpdated  = "receipt.updated"
	realtimeTypeTypingUpdated   = "typing.updated"

	realtimeSignalReady                  = "ready"
	realtimeSignalResyncRequired         = "resync.required"
	realtimeSignalPushPreferencesChanged = "push.preferences.changed"
	realtimeSignalSyncStatus             = "sync.status"
	// Beeper's Bookmarks changed, here or in another Beeper app.
	realtimeSignalBookmarks = "bookmarks.changed"
	// Too many chats changed in one sync to send each: reload the chat list
	// and open chat from the database.
	realtimeSignalChatsChanged = "chats.changed"
)

// realtimeChange is one change sent to the app. Seq increases by one per
// change, so the app can tell when one was dropped.
type realtimeChange[Entry any] struct {
	Type    string  `json:"type"`
	Seq     int     `json:"seq"`
	ChatID  string  `json:"chatID"`
	Entries []Entry `json:"entries,omitempty"`
	// Original messages in this sync, excluding edits, reactions and summaries.
	NewMessageIDs []string `json:"newMessageIDs,omitempty"`
}

// realtimeSignal shares the stream without carrying entries or a sequence.
type realtimeSignal struct {
	Type string `json:"type"`
}

// syncStatusSignal reports the SDK's sync status: "waiting" until the first
// sync of an active period is applied, then "ok", or "erroring" or
// "permanently-failed". It follows the changes from the sync it reports on.
type syncStatusSignal struct {
	Type   string                 `json:"type"`
	Status jsoncmd.SyncStatusType `json:"status"`
}

// eventHub turns sync results into changes for the app's one realtime
// connection. Sync never blocks on it: events queue, and an overflow asks the
// app to reload from the database instead.
type eventHub struct {
	dispatcher *Dispatcher
	eventQueue chan any
	overflowed atomic.Bool

	mu sync.Mutex
	// connectionID identifies the open connection, so a stale handle can't
	// subscribe or close its replacement.
	connectionID uint64
	send         func(payload any)
	seq          int
	// No changes are sent until the app first subscribes.
	subscribed     bool
	messageChatIDs []string

	// The last room metadata seen per room, as JSON. Read and written only
	// by run's goroutine.
	roomMeta map[id.RoomID]string
	// The push rules last signalled, canonicalized. Changing a mute stores
	// the new rules locally and then hears them again from sync; only the
	// first should reload the app. Read and written only by run's goroutine.
	pushRules string
}

// pushRulesChanged reports whether content differs from the push rules last
// signalled, ignoring key order, whitespace and Relay's own notification
// rules, and remembers it. Relay's rules don't change any chat's state, and
// followed Slack threads rewrite theirs as the threads move.
func (h *eventHub) pushRulesChanged(content json.RawMessage) bool {
	var parsed map[string]any
	canonical := string(content)
	if json.Unmarshal(content, &parsed) == nil {
		if global, ok := parsed["global"].(map[string]any); ok {
			if override, ok := global["override"].([]any); ok {
				global["override"] = slices.DeleteFunc(override, func(rule any) bool {
					fields, _ := rule.(map[string]any)
					ruleID, _ := fields["rule_id"].(string)
					return strings.HasPrefix(ruleID, RelayRulePrefix)
				})
			}
		}
		if raw, err := json.Marshal(parsed); err == nil {
			canonical = string(raw)
		}
	}
	if canonical == h.pushRules {
		return false
	}
	h.pushRules = canonical
	return true
}

func newEventHub(dispatcher *Dispatcher) *eventHub {
	h := &eventHub{
		dispatcher: dispatcher,
		eventQueue: make(chan any, realtimeEventQueueSize),
		roomMeta:   make(map[id.RoomID]string),
	}
	go h.run()
	return h
}

func (h *eventHub) enqueue(evt any) {
	select {
	case h.eventQueue <- evt:
	default:
		h.overflowed.Store(true)
	}
}

func (h *eventHub) run() {
	for evt := range h.eventQueue {
		switch evt := evt.(type) {
		case *jsoncmd.Typing:
			h.processTyping(evt)
		case *jsoncmd.SyncComplete:
			if evt != nil {
				h.processSyncComplete(evt)
			}
		case *jsoncmd.EventsDecrypted:
			cli := h.dispatcher.rt.Client()
			if evt == nil || cli == nil {
				break
			}
			room, err := cli.DB.Room.Get(context.Background(), evt.RoomID)
			if err == nil && room != nil {
				// Delayed decryption makes an original message available without
				// another timeline append. The app excludes old messages by time.
				timeline := make([]database.TimelineRowTuple, 0, len(evt.Events))
				for _, decrypted := range evt.Events {
					if decrypted != nil {
						timeline = append(timeline, database.TimelineRowTuple{Event: decrypted.RowID})
					}
				}
				h.processSyncComplete(&jsoncmd.SyncComplete{Rooms: map[id.RoomID]*jsoncmd.SyncRoom{
					evt.RoomID: {Meta: room, Events: evt.Events, Timeline: timeline},
				}})
			}
		case *jsoncmd.SyncStatus:
			if evt != nil {
				h.sendSyncStatus(evt.Type)
			}
		}
		if h.overflowed.Swap(false) {
			// A dropped sync may have changed state this hub remembers.
			clear(h.roomMeta)
			h.pushRules = ""
			h.signal(realtimeSignalResyncRequired)
			// The dropped event may have been a status change.
			h.sendSyncStatus(h.currentSyncStatus())
		}
	}
}

// currentSyncStatus is "waiting" while there's no client.
func (h *eventHub) currentSyncStatus() jsoncmd.SyncStatusType {
	if cli := h.dispatcher.rt.Client(); cli != nil {
		if status := cli.SyncStatus.Load(); status != nil {
			return status.Type
		}
	}
	return jsoncmd.SyncStatusWaiting
}

func (h *eventHub) sendSyncStatus(status jsoncmd.SyncStatusType) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.send != nil {
		h.send(syncStatusSignal{Type: realtimeSignalSyncStatus, Status: status})
	}
}

// OpenRealtime makes connectionID the app's realtime connection, replacing
// any earlier one.
func (s *Dispatcher) OpenRealtime(connectionID uint64, send func(payload any)) {
	h := s.events
	h.mu.Lock()
	defer h.mu.Unlock()
	h.connectionID, h.send, h.seq = connectionID, send, 0
	h.subscribed, h.messageChatIDs = false, nil
	send(realtimeSignal{Type: realtimeSignalReady})
	send(syncStatusSignal{Type: realtimeSignalSyncStatus, Status: h.currentSyncStatus()})
}

// SubscribeRealtime selects which chats get message updates. Sidebar updates
// always cover every chat.
func (s *Dispatcher) SubscribeRealtime(connectionID uint64, messageChatIDs []string) error {
	for _, roomID := range messageChatIDs {
		if strings.TrimSpace(roomID) == "" || roomID == "*" {
			return errors.New("message subscriptions require explicit room IDs")
		}
	}
	h := s.events
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.connectionID != connectionID || h.send == nil {
		return errors.New("realtime connection is closed")
	}
	h.subscribed, h.messageChatIDs = true, slices.Clone(messageChatIDs)
	return nil
}

func (s *Dispatcher) CloseRealtime(connectionID uint64) {
	h := s.events
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.connectionID == connectionID {
		h.connectionID, h.send = 0, nil
	}
}

// isWatching reports whether the app wants this chat's changes. Message and
// receipt details only go to chats the app subscribed to.
func (h *eventHub) isWatching(chatID string, detailed bool) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.send != nil && h.subscribed && (!detailed || slices.Contains(h.messageChatIDs, chatID))
}

func (h *eventHub) signal(kind string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.send != nil {
		h.send(realtimeSignal{Type: kind})
	}
}

func sendChange[Entry any](h *eventHub, kind, chatID string, entries []Entry, newMessageIDs []string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.send == nil {
		return
	}
	h.seq++
	h.send(realtimeChange[Entry]{Type: kind, Seq: h.seq, ChatID: chatID, Entries: entries, NewMessageIDs: newMessageIDs})
}
