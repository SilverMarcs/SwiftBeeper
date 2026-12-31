// Package notifications decrypts one notified event without opening a database,
// starting sync, or modifying the app's Olm account.
package notifications

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"

	"relay/core/internal/polls"
)

// ErrSuppressed distinguishes a known irrelevant event from a failed fetch.
// Only the latter should fall back to a generic alert.
var ErrSuppressed = errors.New("notification suppressed")

// Credentials are the parts of the app's session the extension needs.
type Credentials struct {
	Homeserver  string      `json:"homeserver"`
	UserID      id.UserID   `json:"userID"`
	DeviceID    id.DeviceID `json:"deviceID"`
	AccessToken string      `json:"accessToken"`
	BackupKey   string      `json:"backupKey"`
}

type Request struct {
	Credentials
	RoomID        id.RoomID           `json:"roomID"`
	EventID       id.EventID          `json:"eventID"`
	WorkspaceIcon id.ContentURIString `json:"workspaceIcon"`
	RoomBlocked   bool                `json:"roomBlocked"`
	// Optional extension cache for presentation metadata and encrypted backups.
	CacheDirectory string `json:"cacheDirectory"`
}

type Preview struct {
	Title         string        `json:"title"`
	Body          string        `json:"body"`
	SenderID      string        `json:"senderID"`
	SenderName    string        `json:"senderName"`
	IsGroup       bool          `json:"isGroup"`
	Avatar        []byte        `json:"avatar,omitempty"`
	Recipients    []Participant `json:"recipients,omitempty"`
	TargetEventID id.EventID    `json:"targetEventID,omitempty"`
}

// Exceptions belong to the event, even when its preview is unavailable.
type Decision struct {
	Preview        *Preview   `json:"preview,omitempty"`
	MentionsMe     bool       `json:"mentionsMe"`
	FollowedThread bool       `json:"followedThread"`
	ThreadRootID   id.EventID `json:"threadRootID,omitempty"`
}

type Participant struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

// One client per extension process, so a burst of pushes shares its connection
// to the homeserver instead of a fresh TLS handshake per push.
var httpClient = &http.Client{Timeout: 8 * time.Second}

// When the last push started, in Unix nanoseconds. iOS freezes the extension
// between pushes, so a connection idle longer than idleConnectionLimit is
// likely dead and requests on it would hang until they time out.
var lastFetch atomic.Int64

const idleConnectionLimit = 10 * time.Second

// Fetch builds the preview for one notified event.
func Fetch(ctx context.Context, req Request) (*Decision, error) {
	if req.RoomID == "" || req.EventID == "" || req.AccessToken == "" || !strings.HasPrefix(req.Homeserver, "https://") {
		return nil, errors.New("invalid notification context")
	}
	cli, err := mautrix.NewClient(req.Homeserver, req.UserID, req.AccessToken)
	if err != nil {
		return nil, err
	}
	if now := time.Now(); now.Sub(time.Unix(0, lastFetch.Swap(now.UnixNano()))) > idleConnectionLimit {
		httpClient.CloseIdleConnections()
	}
	cli.Client = httpClient
	ctx = mautrix.WithMaxRetries(ctx, 0)
	store := newCache(req)
	evt, err := cli.GetEvent(ctx, req.RoomID, req.EventID)
	if err != nil {
		return nil, err
	}
	if evt == nil || evt.ID != req.EventID || (evt.RoomID != "" && evt.RoomID != req.RoomID) {
		return nil, errors.New("event mismatch")
	}
	if evt.Sender == req.UserID || evt.Unsigned.RedactedBecause != nil {
		return nil, ErrSuppressed
	}
	content := evt.Content.VeryRaw
	typ := evt.Type.Type
	decision := &Decision{}
	if err := decision.readMetadata(content, req.UserID); err != nil {
		return nil, err
	}
	if typ == event.EventEncrypted.Type {
		typ, content, err = decryptWithBackup(ctx, cli, req, evt.Sender, content, store)
		if err == nil {
			if err := decision.readMetadata(content, req.UserID); err != nil {
				return nil, err
			}
		}
	}
	if req.RoomBlocked && !decision.MentionsMe {
		if decision.ThreadRootID != "" {
			decision.FollowedThread = threadException(ctx, cli, store, req, evt, decision.ThreadRootID)
		}
		if !decision.FollowedThread {
			return nil, ErrSuppressed
		}
	}
	if err != nil {
		// A verified outer mention or thread still merits the generic alert
		// when the encrypted session has not reached the backup yet.
		return decision, nil
	}
	body, targetEventID, err := notificationBody(ctx, cli, req, evt.Sender, typ, content)
	if err != nil {
		return nil, err
	}

	// Only resolve presentation metadata for events that can produce an alert.
	// All four lookups share a deadline and run concurrently on a cache miss.
	metadataCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	var roomName event.RoomNameEventContent
	var roomAvatar event.RoomAvatarEventContent
	var ownMembership event.MemberEventContent
	var sender string
	var senderAvatar id.ContentURIString
	var lookups sync.WaitGroup
	lookups.Add(4)
	go func() {
		defer lookups.Done()
		roomName = metadata(store, "room-names", req.RoomID.String(), func(out *event.RoomNameEventContent) error {
			return cli.StateEvent(metadataCtx, req.RoomID, event.StateRoomName, "", out)
		})
	}()
	go func() {
		defer lookups.Done()
		roomAvatar = metadata(store, "room-avatars", req.RoomID.String(), func(out *event.RoomAvatarEventContent) error {
			return cli.StateEvent(metadataCtx, req.RoomID, event.StateRoomAvatar, "", out)
		})
	}()
	go func() {
		defer lookups.Done()
		ownMembership = metadata(store, "room-memberships", req.RoomID.String(), func(out *event.MemberEventContent) error {
			return cli.StateEvent(metadataCtx, req.RoomID, event.StateMember, req.UserID.String(), out)
		})
	}()
	go func() {
		defer lookups.Done()
		sender, senderAvatar = senderProfile(metadataCtx, cli, store, req.RoomID, evt.Sender, targetEventID != "")
	}()
	lookups.Wait()
	title := sender
	name := strings.TrimSpace(roomName.Name)
	isGroup := name != "" && name != sender && !ownMembership.IsDirect
	var recipients []Participant
	if name == "" && !ownMembership.IsDirect {
		// Bridges can omit m.room.name for group DMs. Additional people,
		// excluding the service bot, distinguish them from one-to-one chats.
		recipients = fetchRecipients(ctx, cli, store, req.RoomID, req.UserID, evt.Sender)
		if len(recipients) > 0 {
			isGroup = true
			var names []string
			if targetEventID == "" {
				// A reaction already names its sender before the group.
				names = append(names, sender)
			}
			for _, recipient := range recipients {
				names = append(names, recipient.Name)
			}
			name = strings.Join(names, ", ")
		}
	}
	if name != "" {
		title = name
	}
	avatarURL := roomAvatar.URL
	if !isGroup && avatarURL == "" {
		avatarURL = senderAvatar
	}
	preview := &Preview{Title: truncate(title, 120), Body: truncate(body, 500),
		SenderID: evt.Sender.String(), SenderName: truncate(sender, 120), IsGroup: isGroup,
		Recipients: recipients, TargetEventID: targetEventID}
	var extras sync.WaitGroup
	extras.Add(1)
	go func() {
		defer extras.Done()
		// Share one deadline across the reactor, room and workspace photos.
		avatarCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
		defer cancel()
		if isGroup && targetEventID != "" && senderAvatar != avatarURL {
			preview.Avatar = fetchAvatar(avatarCtx, cli, store, senderAvatar)
			if preview.Avatar != nil {
				return
			}
		}
		preview.Avatar = fetchAvatar(avatarCtx, cli, store, avatarURL)
		if isGroup && preview.Avatar == nil && req.WorkspaceIcon != "" && req.WorkspaceIcon != avatarURL {
			preview.Avatar = fetchAvatar(avatarCtx, cli, store, req.WorkspaceIcon)
		}
	}()
	if isGroup && recipients == nil {
		extras.Add(1)
		go func() {
			defer extras.Done()
			preview.Recipients = fetchRecipients(ctx, cli, store, req.RoomID, req.UserID, evt.Sender)
		}()
	}
	extras.Wait()
	decision.Preview = preview
	return decision, nil
}

// An encrypted event can expose relations and recipients outside the
// ciphertext. Reject edits even when the backup key is missing, and also
// check the decrypted content before formatting any event type.
func (d *Decision) readMetadata(content json.RawMessage, me id.UserID) error {
	var fields struct {
		Relation event.RelatesTo `json:"m.relates_to"`
		Mentions event.Mentions  `json:"m.mentions"`
	}
	if err := json.Unmarshal(content, &fields); err != nil {
		return err
	}
	switch fields.Relation.Type {
	case event.RelReplace:
		return ErrSuppressed
	case event.RelThread:
		if d.ThreadRootID == "" {
			d.ThreadRootID = fields.Relation.EventID
		}
	}
	d.MentionsMe = d.MentionsMe || (me != "" && fields.Mentions.Has(me))
	return nil
}

// notificationBody describes a message, or a reaction to one of the user's
// messages, in which case it also returns the reacted-to event.
func notificationBody(ctx context.Context, cli *mautrix.Client, req Request, sender id.UserID, typ string, content json.RawMessage) (string, id.EventID, error) {
	if typ == event.EventReaction.Type {
		var reaction event.ReactionEventContent
		if err := json.Unmarshal(content, &reaction); err != nil {
			return "", "", err
		}
		if req.UserID == "" || sender == req.UserID || reaction.RelatesTo.Type != event.RelAnnotation ||
			reaction.RelatesTo.EventID == "" || strings.TrimSpace(reaction.RelatesTo.Key) == "" {
			return "", "", ErrSuppressed
		}
		target, err := cli.GetEvent(ctx, req.RoomID, reaction.RelatesTo.EventID)
		if err != nil {
			return "", "", err
		}
		if target == nil || target.ID != reaction.RelatesTo.EventID || target.Sender != req.UserID ||
			(target.RoomID != "" && target.RoomID != req.RoomID) ||
			(target.Type != event.EventMessage && target.Type != event.EventEncrypted && target.Type != event.EventSticker && !polls.IsStart(target.Type.Type)) {
			return "", "", ErrSuppressed
		}
		key := truncate(reactionPreviewKey(reaction.RelatesTo.Key, content), 64)
		if quote := reactionQuote(ctx, cli, req, target); quote != "" {
			return "Reacted " + key + " to “" + truncate(quote, 400) + "”", target.ID, nil
		}
		return "Reacted " + key + " to your message", target.ID, nil
	}
	body, err := messageBody(typ, content, false)
	if err == nil && strings.TrimSpace(body) == "" {
		body = "New message"
	}
	return body, "", err
}

// The target was already fetched to verify ownership. Its text is optional:
// a missing backup must not cost us the reaction or its tap destination.
func reactionQuote(ctx context.Context, cli *mautrix.Client, req Request, target *event.Event) string {
	if target.Unsigned.RedactedBecause != nil {
		return ""
	}
	if relations := target.Unsigned.Relations; relations != nil {
		if _, edited := relations.Raw[event.RelReplace]; edited {
			return "" // The original may contain text the author removed.
		}
	}
	typ, content := target.Type.Type, target.Content.VeryRaw
	if typ == event.EventEncrypted.Type {
		ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
		defer cancel()
		var err error
		typ, content, err = decryptWithBackup(ctx, cli, req, target.Sender, content, newCache(req))
		if err != nil {
			return ""
		}
	}
	body, err := messageBody(typ, content, true)
	if err != nil {
		return ""
	}
	return strings.Join(strings.Fields(body), " ")
}

func messageBody(typ string, content json.RawMessage, quoted bool) (string, error) {
	if polls.IsStart(typ) {
		return polls.Summary(content), nil
	}
	if typ != event.EventMessage.Type && typ != event.EventSticker.Type {
		return "", ErrSuppressed
	}
	var message event.MessageEventContent
	if err := json.Unmarshal(content, &message); err != nil {
		return "", err
	}
	if message.RelatesTo.GetReplaceID() != "" {
		return "", ErrSuppressed
	}
	message.RemoveReplyFallback()
	if quoted {
		// Ordinary alerts may rely on this prefix to identify a bridged author.
		message.RemovePerMessageProfileFallback()
	}
	return messageSummary(typ, &message), nil
}

// messageSummary is a message's notification text. Media leads with an emoji
// for its kind, then the authored caption, or the kind's name without one.
// Matrix media fills Body with the filename when there's no caption, so the
// caption comes from GetCaption rather than Body.
func messageSummary(typ string, message *event.MessageEventContent) string {
	if typ == event.EventSticker.Type {
		// A sticker's body is its alt text, which bridges set to the emoji
		// it stands for.
		if alt := strings.TrimSpace(message.Body); isEmojiOnly(alt) {
			return alt + " Sticker"
		}
		return "Sticker"
	}
	caption := plainText(strings.TrimSpace(message.GetCaption()))
	withCaption := func(emoji, name string) string {
		if caption == "" {
			return emoji + " " + name
		}
		return emoji + " " + caption
	}
	switch message.MsgType {
	case event.MsgImage:
		if message.Info != nil && (message.Info.MauGIF || message.Info.MimeType == "image/gif") {
			return withCaption("🎞️", "GIF")
		}
		return withCaption("📷", "Photo")
	case event.MsgVideo:
		if message.Info != nil && message.Info.MauGIF {
			return withCaption("🎞️", "GIF")
		}
		return withCaption("🎥", "Video")
	case event.MsgAudio:
		if message.MSC3245Voice != nil {
			return withCaption("🎤", "Voice message")
		}
		return withCaption("🎵", "Audio")
	case event.MsgFile:
		name := strings.TrimSpace(message.GetFileName())
		if name == "" {
			name = "File"
		}
		return withCaption("📎", name)
	case event.MsgLocation:
		return "📍 Location"
	}
	// Formatted messages carry their Markdown source as the plain body.
	return plainText(message.Body)
}

// isEmojiOnly reports whether s is one or more emoji, with their joiners,
// variation selectors and skin tone modifiers.
func isEmojiOnly(s string) bool {
	if s == "" {
		return false
	}
	hasEmoji := false
	for _, r := range s {
		switch {
		case r == 0x200D || r == 0xFE0F || (r >= 0x1F3FB && r <= 0x1F3FF) || (r >= 0xE0020 && r <= 0xE007F):
			// Zero-width joiner, emoji presentation, skin tones, flag tags.
		case (r >= 0x1F000 && r <= 0x1FAFF) || (r >= 0x2600 && r <= 0x27BF) || (r >= 0x2B00 && r <= 0x2BFF) ||
			(r >= 0x2190 && r <= 0x21FF) || (r >= 0x2300 && r <= 0x23FF) || r == 0x00A9 || r == 0x00AE ||
			r == 0x203C || r == 0x2049 || r == 0x2122 || r == 0x2139 || r == 0x3030 || r == 0x303D:
			hasEmoji = true
		default:
			return false
		}
	}
	return hasEmoji
}

func truncate(s string, limit int) string {
	runes := []rune(s)
	if len(runes) > limit {
		return string(runes[:limit]) + "…"
	}
	return s
}

// reactionPreviewKey is how a notification names a reaction: its emoji, or a
// custom emoji's shortcode in place of its image's mxc:// URL.
func reactionPreviewKey(key string, content json.RawMessage) string {
	key = strings.TrimSpace(key)
	if !strings.HasPrefix(key, "mxc://") {
		return key
	}
	var custom struct {
		Shortcode string `json:"com.beeper.reaction.shortcode"`
	}
	if json.Unmarshal(content, &custom) == nil && strings.TrimSpace(custom.Shortcode) != "" {
		return strings.TrimSpace(custom.Shortcode)
	}
	return "a custom emoji"
}
