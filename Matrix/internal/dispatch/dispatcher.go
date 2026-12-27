// Package dispatch maps the Swift app's JSON commands to Matrix operations on
// the local gomuks client, and turns sync results into realtime changes.
package dispatch

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync/atomic"

	"go.mau.fi/gomuks/pkg/hicli/jsoncmd"

	"relay/core/internal/gomuksruntime"
	"relay/core/internal/wire"
)

// Dispatcher maps in-process Swift commands to Matrix operations.
type Dispatcher struct {
	rt     *gomuksruntime.Runtime
	events *eventHub
	sends  *sendWaiters
	assets *assetCache
	// The accounts parsed from the last bridge state read.
	accountsCache accountsCache
	// The profile the server last gave for the signed-in user.
	ownProfile   atomic.Pointer[wire.User]
	threads      threadFollows
	searchIndex  messageSearchIndex
	linkPreviews linkPreviewCache
	bookmarks    bookmarkState
	customEmoji  customEmojiCache
}

func New(rt *gomuksruntime.Runtime) *Dispatcher {
	s := &Dispatcher{rt: rt, sends: newSendWaiters(), assets: newAssetCache()}
	s.events = newEventHub(s)
	rt.SetEventHandler(s.receive)
	return s
}

// receive takes every SDK event: send results go to their waiters, the rest
// to the realtime hub.
func (s *Dispatcher) receive(evt any) {
	if complete, ok := evt.(*jsoncmd.SendComplete); ok {
		s.sends.finish(complete)
	}
	s.events.enqueue(evt)
}

// Execute runs one command. Login commands work without a session; every
// other command requires one.
func (s *Dispatcher) Execute(ctx context.Context, action string, input json.RawMessage) (any, error) {
	switch action {
	case "state":
		return s.clientState()
	case "beeper-start-login":
		return s.beeperStartLogin(ctx, input)
	case "beeper-request-code":
		return s.beeperRequestCode(ctx, input)
	case "beeper-submit-code":
		return s.beeperSubmitCode(ctx, input)
	case "login-custom":
		return s.loginCustom(ctx, input)
	case "verify":
		return s.verify(ctx, input)
	}
	if err := s.requireLoggedInSession(); err != nil {
		return nil, err
	}
	switch action {
	case "session":
		return s.getSession(ctx)
	case "list-accounts":
		return s.listAccounts(ctx)
	case "list-chats":
		return s.listChats(ctx, input, chatPageSize)
	case "search-chats":
		return s.listChats(ctx, input, searchChatsLimit)
	case "get-chat":
		return s.getChat(ctx, input)
	case "get-chat-participant":
		return s.getChatParticipant(ctx, input)
	case "find-direct-chat":
		return s.findDirectChat(ctx, input)
	case "search-messages":
		return s.searchMessages(ctx, input)
	case "get-chat-info":
		return s.getChatInfo(ctx, input)
	case "list-chat-media":
		return s.listChatMedia(ctx, input)
	case "list-common-chats":
		return s.listCommonChats(ctx, input)
	case "delete-chat":
		return s.deleteChat(ctx, input)
	case "leave-chat":
		return s.leaveChat(ctx, input)
	case "archive-chat":
		return s.archiveChat(ctx, input)
	case "mute-chat":
		return s.muteChat(ctx, input)
	case "pin-chat":
		return s.pinChat(ctx, input)
	case "mark-chat-read":
		return s.markChatRead(ctx, input)
	case "mark-chat-unread":
		return s.markChatUnread(ctx, input)
	case "list-messages":
		return s.listMessages(ctx, input)
	case "list-unread-mentions":
		return s.listUnreadMentions(ctx, input)
	case "load-server-history":
		return s.loadServerHistory(ctx, input)
	case "get-messages":
		return s.getMessages(ctx, input)
	case "list-thread":
		return s.listThread(ctx, input)
	case "list-unread-threads":
		return s.listUnreadThreads(ctx, input)
	case "mark-thread-seen":
		return s.markThreadSeen(ctx, input)
	case "load-thread-history":
		return s.loadThreadHistory(ctx, input)
	case "resolve-media":
		return s.resolveMedia(ctx, input)
	case "get-link-preview":
		return s.getLinkPreview(ctx, input)
	case "send-message":
		return s.sendMessage(ctx, input, false)
	case "clear-media-cache":
		return wire.Success, s.ClearMediaCache()
	case "share-message":
		return s.sendMessage(ctx, input, true)
	case "forward-messages":
		return s.forwardMessages(ctx, input)
	case "edit-message":
		return s.editMessage(ctx, input)
	case "add-reaction":
		return s.addReaction(ctx, input)
	case "remove-reaction":
		return s.removeReaction(ctx, input)
	case "vote-poll":
		return s.votePoll(ctx, input)
	case "delete-message":
		return s.deleteMessage(ctx, input)
	case "set-message-bookmark":
		return s.setMessageBookmark(ctx, input)
	case "list-message-bookmarks":
		return s.listMessageBookmarks(ctx, input)
	default:
		return nil, fmt.Errorf("unknown Matrix command: %s", action)
	}
}

func (s *Dispatcher) requireLoggedInSession() error {
	cli := s.rt.Client()
	if cli == nil || cli.Account == nil || cli.Client == nil || cli.Client.HomeserverURL == nil {
		return errors.New("A logged-in Matrix session is required")
	}
	return nil
}

// decodeJSON reads a command's arguments, which share the JSON object with
// its action name.
func decodeJSON(input json.RawMessage, out any) error {
	if err := json.Unmarshal(input, out); err != nil {
		return fmt.Errorf("invalid arguments: %w", err)
	}
	return nil
}

// required trims an argument and reports it by name when it is empty.
func required(value, name string) (string, error) {
	value = strings.TrimSpace(value)
	if value == "" {
		return "", errors.New(name + " is required")
	}
	return value, nil
}

// sqlSlots returns count comma-separated SQL placeholders.
func sqlSlots(count int) string { return strings.TrimSuffix(strings.Repeat("?,", count), ",") }

// sqlStrings lists constant strings as SQL literals, for an IN (...) list.
func sqlStrings(values []string) string { return "'" + strings.Join(values, "','") + "'" }

func randomID() string {
	buf := make([]byte, 16)
	_, _ = rand.Read(buf)
	return hex.EncodeToString(buf)
}
