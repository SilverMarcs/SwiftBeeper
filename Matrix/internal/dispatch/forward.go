package dispatch

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"

	"relay/core/internal/wire"
)

var errNotForwardable = errors.New("This message can’t be forwarded")

// forwardedPart is one message ready to send again.
type forwardedPart struct {
	evtType event.Type
	content *event.MessageEventContent
}

// forwardMessages sends copies of messages, as they read after any edits, to
// another chat, in the order given, and returns once the server has them
// all. A photo gallery's parts come as one call. Media reuses the original's
// upload, encryption keys included, so nothing is downloaded or uploaded
// again and the target's bridge fetches it like any other media. Where the
// target's network refuses captions, the captions follow all the media as
// messages of their own, the order the app sends an album in.
func (s *Dispatcher) forwardMessages(ctx context.Context, input json.RawMessage) (any, error) {
	var req struct {
		ChatID     string   `json:"chatID"`
		FromChatID string   `json:"fromChatID"`
		MessageIDs []string `json:"messageIDs"`
	}
	if err := decodeJSON(input, &req); err != nil {
		return nil, err
	}
	chatID, err := required(req.ChatID, "chatID")
	if err != nil {
		return nil, err
	}
	if len(req.MessageIDs) == 0 {
		return nil, errors.New("messageIDs is required")
	}
	roomID := id.RoomID(chatID)
	cli := s.rt.Client()
	if room, err := cli.DB.Room.Get(ctx, roomID); err != nil {
		return nil, fmt.Errorf("failed to get room: %w", err)
	} else if room == nil {
		return nil, errors.New("Chat not found")
	}

	// Every part is checked before anything is sent.
	parts := make([]forwardedPart, 0, len(req.MessageIDs))
	for _, messageID := range req.MessageIDs {
		part, err := s.loadForwardedPart(ctx, req.FromChatID, messageID)
		if err != nil {
			return nil, err
		}
		parts = append(parts, part)
	}
	var captions []forwardedPart
	for _, part := range parts {
		if isMediaContent(part.content) && part.content.GetCaption() != "" && s.rejectsCaption(ctx, roomID, part.content) {
			captions = append(captions, forwardedPart{event.EventMessage, splitCaption(part.content)})
		}
	}
	for _, part := range append(parts, captions...) {
		sent, err := cli.Send(ctx, roomID, part.evtType, part.content, false, false)
		if err != nil {
			return nil, fmt.Errorf("failed to forward message: %w", err)
		}
		if err = s.sends.wait(ctx, cli, sent); err != nil {
			return nil, err
		}
	}
	s.clearUnreadMarkerAfterSend(ctx, roomID)
	return wire.Success, nil
}

// loadForwardedPart reads a message as it reads after any edits and readies
// it to send again.
func (s *Dispatcher) loadForwardedPart(ctx context.Context, chatID, messageID string) (forwardedPart, error) {
	sourceRoomID, eventID, err := messageTarget(chatID, messageID)
	if err != nil {
		return forwardedPart{}, err
	}
	cli := s.rt.Client()
	source, err := cli.DB.Event.GetByID(ctx, eventID)
	if err != nil {
		return forwardedPart{}, fmt.Errorf("failed to get message: %w", err)
	} else if source == nil || source.RoomID != sourceRoomID {
		return forwardedPart{}, errors.New("Message not found")
	} else if source.RedactedBy != "" {
		return forwardedPart{}, errNotForwardable
	}
	evtType := source.GetType()
	if evtType.Type != event.EventMessage.Type && evtType.Type != event.EventSticker.Type {
		return forwardedPart{}, errNotForwardable
	}
	if err = s.populateLastEditRefs(ctx, []*database.Event{source}); err != nil {
		return forwardedPart{}, err
	}
	var content event.MessageEventContent
	if err = json.Unmarshal(source.GetContent(), &content); err != nil {
		return forwardedPart{}, fmt.Errorf("failed to read message: %w", err)
	}
	if !prepareForwardedContent(&content, evtType) {
		return forwardedPart{}, errNotForwardable
	}
	return forwardedPart{evtType, &content}, nil
}

// prepareForwardedContent turns a received message into one the user sends
// afresh: no reply, thread or edit relation, nobody notified, and none of
// the original sender's profile or the bridge's metadata. Media keeps its
// upload, thumbnail and voice-note marker; link previews stay too. It
// reports false for content that isn't a message a person wrote.
func prepareForwardedContent(content *event.MessageEventContent, evtType event.Type) bool {
	content.RemoveReplyFallback()
	content.RemovePerMessageProfileFallback()
	removeForwardedNotice(content)

	if evtType.Type == event.EventSticker.Type {
		if !isMediaContent(content) {
			return false
		}
	} else {
		switch content.MsgType {
		case event.MsgText, event.MsgImage, event.MsgVideo, event.MsgAudio, event.MsgFile, event.MsgLocation:
		case event.MsgNotice, event.MsgEmote:
			// Sent by the user, a bot's notice or someone's "/me" reads as
			// plain text.
			content.MsgType = event.MsgText
		default:
			return false
		}
	}
	if !isMediaContent(content) && content.MsgType != event.MsgLocation && strings.TrimSpace(content.Body) == "" {
		return false
	}

	content.RelatesTo = nil
	content.NewContent = nil
	// An empty list notifies nobody, where an absent one would let clients
	// fall back to matching names in the body.
	content.Mentions = &event.Mentions{}
	content.BeeperPerMessageProfile = nil
	content.BeeperActionMessage = nil
	content.BeeperDisappearingTimer = nil
	content.MessageSendRetry = nil
	content.MSC4391BotCommand = nil
	content.To, content.FromDevice, content.Methods = "", "", nil
	return true
}

func isMediaContent(content *event.MessageEventContent) bool {
	return content.URL != "" || (content.File != nil && content.File.URL != "")
}

// splitCaption strips media content's caption, leaving the filename as its
// body the way captionless media is sent, and returns the caption as a text
// message of its own.
func splitCaption(media *event.MessageEventContent) *event.MessageEventContent {
	caption := &event.MessageEventContent{
		MsgType:  event.MsgText,
		Body:     media.Body,
		Mentions: &event.Mentions{},
	}
	if media.Format == event.FormatHTML && media.FormattedBody != "" {
		caption.Format = event.FormatHTML
		caption.FormattedBody = media.FormattedBody
	}
	media.Body = media.GetFileName()
	media.FileName = ""
	media.Format = ""
	media.FormattedBody = ""
	return caption
}
