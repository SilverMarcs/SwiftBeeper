package dispatch

import (
	"cmp"
	"context"
	"fmt"
	"maps"
	"slices"
	"strings"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"maunium.net/go/mautrix/id"

	"relay/core/internal/polls"
	"relay/core/internal/wire"
)

// Claude Duet offers replies to pick from under its messages. Its bridge has
// no event for them, so its bot posts each set as a poll in a thread on the
// message, voting sends the pick, and the poll ends once you've replied. Only
// the suggestions are the bot's polls: Claude's approval requests come from
// Claude's ghost. Relay shows an open set under its message, and neither the
// poll nor the thread holding it.
const (
	duetBotID       id.UserID = "@claude-duetbot:" + hungryservServerName
	duetGhostPrefix           = "@claude-duet_"
)

// suggestedRepliesSQL matches sets of suggested replies, as isSuggestedReplies
// does for a loaded event.
var suggestedRepliesSQL = `(sender='` + string(duetBotID) + `' AND relation_type='m.thread'
	AND COALESCE(decrypted_type,type) IN (` + sqlStrings(polls.StartTypes) + `))`

// suggestedRepliesQuery reads the sets in the given threads, oldest first,
// with the SDK's event columns so rows scan into database.Event. %s is the
// slots for the threads' roots.
var suggestedRepliesQuery = `
	SELECT rowid, -1,
	       room_id, event_id, sender, type, state_key, timestamp, content, decrypted, decrypted_type,
	       unsigned, local_content, transaction_id, redacted_by, relates_to, relation_type,
	       megolm_session_id, decryption_error, send_error, reactions, last_edit_rowid, unread_type
	FROM event
	WHERE room_id = ? AND relates_to IN (%s) AND redacted_by IS NULL AND ` + suggestedRepliesSQL + `
	ORDER BY timestamp, rowid`

// isSuggestedReplies reports whether evt is a set of suggested replies.
func isSuggestedReplies(evt *database.Event) bool {
	return evt.Sender == duetBotID && threadRootOf(evt) != "" && polls.IsStart(evt.GetType().Type)
}

// suggestedRepliesTarget is the message a set of suggested replies answers:
// the thread's latest when it was posted, or its root.
func suggestedRepliesTarget(evt *database.Event) id.EventID {
	return cmp.Or(evt.GetReplyTo(), threadRootOf(evt))
}

// applySuggestedReplies sets SuggestedReplies on the messages whose latest
// set is still open. Messages still show when their suggestions can't be read.
func (s *Dispatcher) applySuggestedReplies(ctx context.Context, roomID id.RoomID, messages []wire.Message) {
	args := []any{roomID}
	for _, message := range messages {
		if strings.HasPrefix(message.SenderID, duetGhostPrefix) && !message.IsDeleted {
			args = append(args, cmp.Or(message.ThreadRootID, message.ID))
		}
	}
	if len(args) == 1 {
		return
	}
	sets, err := s.rt.Client().DB.Event.QueryMany(ctx, fmt.Sprintf(suggestedRepliesQuery, sqlSlots(len(args)-1)), args...)
	if err != nil {
		return
	}
	// The votes and ends count as on any other poll.
	pollByTarget := make(map[string]wire.Message, len(sets))
	for _, evt := range sets {
		if _, poll, ok := polls.Parse(evt.GetContent()); ok {
			pollByTarget[string(suggestedRepliesTarget(evt))] = wire.Message{ID: string(evt.ID), SenderID: string(evt.Sender), Poll: &poll}
		}
	}
	s.applyPollVotes(ctx, roomID, slices.Collect(maps.Values(pollByTarget)))
	for index := range messages {
		if message, ok := pollByTarget[messages[index].ID]; ok && !messages[index].IsDeleted {
			messages[index].SuggestedReplies = openSuggestedReplies(message.ID, message.Poll)
		}
	}
}

// openSuggestedReplies is a counted poll's options to pick from, or nil once
// it has ended.
func openSuggestedReplies(pollID string, poll *wire.Poll) *wire.SuggestedReplies {
	if poll.IsEnded {
		return nil
	}
	suggestions := &wire.SuggestedReplies{PollID: pollID, Options: make([]wire.SuggestedReply, 0, len(poll.Answers))}
	for _, answer := range poll.Answers {
		suggestions.Options = append(suggestions.Options, wire.SuggestedReply{ID: answer.ID, Text: answer.Text})
	}
	if len(poll.MySelections) > 0 {
		suggestions.PickedID = poll.MySelections[0]
	}
	return suggestions
}
