package dispatch

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"

	"relay/core/internal/polls"
	"relay/core/internal/wire"
)

// pollVoterSample is how many voters each answer carries for its avatars.
const pollVoterSample = 3

// pollRelationsQuery reads the responses and ends pointing at polls, oldest
// first, with the SDK's event columns so rows scan into database.Event.
// Local echoes count, so a vote shows as soon as it's cast, and so do this
// device's sent votes, which keep the SDK's unsent mark: only real send errors
// leave a vote out. %s is the slots for the polls' IDs.
var pollRelationsQuery = `
	SELECT rowid, -1,
	       room_id, event_id, sender, type, state_key, timestamp, content, decrypted, decrypted_type,
	       unsigned, local_content, transaction_id, redacted_by, relates_to, relation_type,
	       megolm_session_id, decryption_error, send_error, reactions, last_edit_rowid, unread_type
	FROM event
	WHERE room_id = ? AND relation_type = 'm.reference' AND redacted_by IS NULL
	  AND COALESCE(send_error,'') IN (` + sqlStrings([]string{"", sdkUnsentMark}) + `)
	  AND COALESCE(decrypted_type,type) IN (` + sqlStrings(slices.Concat(polls.ResponseTypes, polls.EndTypes)) + `)
	  AND relates_to IN (%s)
	ORDER BY timestamp, rowid`

// applyPollVotes counts the votes on every poll among messages. Polls whose
// votes can't be read still show their options.
func (s *Dispatcher) applyPollVotes(ctx context.Context, roomID id.RoomID, messages []wire.Message) {
	args := []any{roomID}
	for _, message := range messages {
		if message.Poll != nil {
			args = append(args, message.ID)
		}
	}
	if len(args) == 1 {
		return
	}
	cli := s.rt.Client()
	relations, err := cli.DB.Event.QueryMany(ctx, fmt.Sprintf(pollRelationsQuery, sqlSlots(len(args)-1)), args...)
	if err != nil {
		return
	}
	byPoll := make(map[id.EventID][]*database.Event)
	for _, relation := range relations {
		byPoll[relation.RelatesTo] = append(byPoll[relation.RelatesTo], relation)
	}
	profiles := s.loadMembersForEvents(ctx, relations)[roomID]
	powerLevels := s.roomPowerLevels(ctx, roomID)
	for _, message := range messages {
		if message.Poll != nil {
			countPollVotes(message.Poll, byPoll[id.EventID(message.ID)], id.UserID(message.SenderID), powerLevels, cli.Account.UserID, profiles)
		}
	}
}

// countPollVotes fills poll's tallies from its responses and ends, oldest
// first. Only the poll's sender, or someone allowed to delete messages, can
// end it, and responses after its end don't count.
func countPollVotes(poll *wire.Poll, relations []*database.Event, pollSender id.UserID, powerLevels *event.PowerLevelsEventContent, me id.UserID, profiles map[string]wire.User) {
	endedAt := int64(-1)
	for _, relation := range relations {
		if polls.IsEnd(relation.GetType().Type) && canEndPoll(relation.Sender, pollSender, powerLevels) {
			endedAt = relation.Timestamp.UnixMilli()
			break
		}
	}
	poll.IsEnded = endedAt >= 0
	indexByID := make(map[string]int, len(poll.Answers))
	for index, answer := range poll.Answers {
		indexByID[answer.ID] = index
	}
	// Each voter's latest response, the latest voters last.
	latest := make(map[id.UserID][]string)
	var order []id.UserID
	for _, relation := range relations {
		evtType := relation.GetType().Type
		if !polls.IsResponse(evtType) || (poll.IsEnded && relation.Timestamp.UnixMilli() > endedAt) {
			continue
		}
		var picks []string
		for _, answerID := range polls.ResponseAnswers(evtType, relation.GetContent()) {
			if _, valid := indexByID[answerID]; valid && !slices.Contains(picks, answerID) && len(picks) < poll.MaxSelections {
				picks = append(picks, answerID)
			}
		}
		order = slices.DeleteFunc(order, func(sender id.UserID) bool { return sender == relation.Sender })
		order = append(order, relation.Sender)
		latest[relation.Sender] = picks
	}
	// An empty response withdraws the vote.
	for _, voter := range slices.Backward(order) {
		picks := latest[voter]
		if len(picks) == 0 {
			continue
		}
		poll.VoterCount++
		if voter == me {
			poll.MySelections = picks
		}
		for _, answerID := range picks {
			answer := &poll.Answers[indexByID[answerID]]
			answer.VoteCount++
			if len(answer.Voters) < pollVoterSample {
				user, ok := profiles[string(voter)]
				if !ok {
					user = wire.User{ID: string(voter), IsSelf: voter == me}
				}
				answer.Voters = append(answer.Voters, user)
			}
		}
	}
}

func canEndPoll(sender, pollSender id.UserID, powerLevels *event.PowerLevelsEventContent) bool {
	if sender == pollSender {
		return true
	}
	return powerLevels != nil && powerLevels.GetUserLevel(sender) >= powerLevels.Redact()
}

// roomPowerLevels is the room's power levels, or nil when unknown.
func (s *Dispatcher) roomPowerLevels(ctx context.Context, roomID id.RoomID) *event.PowerLevelsEventContent {
	evt, err := s.rt.Client().DB.CurrentState.Get(ctx, roomID, event.StatePowerLevels, "")
	if err != nil || evt == nil {
		return nil
	}
	var content event.PowerLevelsEventContent
	if json.Unmarshal(evt.GetContent(), &content) != nil {
		return nil
	}
	return &content
}

// votePoll replaces the user's vote on a poll with answerIDs; none withdraws
// it, and returns once the server has the vote. The response uses the poll's
// own namespace, unstable or stable.
func (s *Dispatcher) votePoll(ctx context.Context, input json.RawMessage) (any, error) {
	var req struct {
		ChatID    string   `json:"chatID"`
		MessageID string   `json:"messageID"`
		AnswerIDs []string `json:"answerIDs"`
	}
	if err := decodeJSON(input, &req); err != nil {
		return nil, err
	}
	roomID, pollID, err := messageTarget(req.ChatID, req.MessageID)
	if err != nil {
		return nil, err
	}
	cli := s.rt.Client()
	pollEvent, err := cli.DB.Event.GetByID(ctx, pollID)
	if err != nil {
		return nil, fmt.Errorf("failed to read poll: %w", err)
	}
	var poll wire.Poll
	ok := pollEvent != nil && pollEvent.RoomID == roomID && polls.IsStart(pollEvent.GetType().Type)
	if ok {
		_, poll, ok = polls.Parse(pollEvent.GetContent())
	}
	if !ok {
		return nil, errors.New("Poll not found")
	}
	s.applyPollVotes(ctx, roomID, []wire.Message{{ID: string(pollID), SenderID: string(pollEvent.Sender), Poll: &poll}})
	if poll.IsEnded {
		return nil, errors.New("This poll has ended")
	}
	answers := make([]string, 0, len(req.AnswerIDs))
	for _, answerID := range req.AnswerIDs {
		known := slices.ContainsFunc(poll.Answers, func(answer wire.PollAnswer) bool { return answer.ID == answerID })
		if known && !slices.Contains(answers, answerID) {
			answers = append(answers, answerID)
		}
	}
	if len(answers) > poll.MaxSelections {
		return nil, fmt.Errorf("This poll allows %d choices", poll.MaxSelections)
	}
	relatesTo := event.RelatesTo{Type: event.RelReference, EventID: pollID}
	responseType := event.EventUnstablePollResponse
	var content any
	if pollEvent.GetType().Type == polls.StartType.Type {
		responseType = polls.ResponseType
		content = map[string]any{"m.relates_to": relatesTo, "m.selections": answers}
	} else {
		unstable := &event.PollResponseEventContent{RelatesTo: relatesTo}
		unstable.Response.Answers = answers
		content = unstable
	}
	sent, err := cli.Send(ctx, roomID, responseType, content, false, false)
	if err == nil {
		err = s.sends.wait(ctx, cli, sent)
	}
	if err != nil {
		return nil, fmt.Errorf("failed to vote: %w", err)
	}
	return wire.Success, nil
}
