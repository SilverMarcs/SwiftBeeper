package dispatch

import (
	"encoding/json"
	"testing"
	"time"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"go.mau.fi/util/jsontime"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"

	"relay/core/internal/polls"
	"relay/core/internal/wire"
)

// A Claude Duet suggested-replies poll, as its bridge sends it.
const duetPoll = `{"body":"Suggested replies\n\n1. Install it\n2. Not yet","msgtype":"m.text",
	"m.relates_to":{"event_id":"$root","is_falling_back":true,"m.in_reply_to":{"event_id":"$root"},"rel_type":"m.thread"},
	"org.matrix.msc3381.poll.start":{"answers":[{"id":"0","org.matrix.msc1767.text":"Install it"},{"id":"1","org.matrix.msc1767.text":"Not yet"}],
	"kind":"org.matrix.msc3381.poll.disclosed","max_selections":1,"question":{"org.matrix.msc1767.text":"Suggested replies"}}}`

func TestParsePoll(t *testing.T) {
	question, poll, ok := polls.Parse(json.RawMessage(duetPoll))
	if !ok || question != "Suggested replies" || poll.MaxSelections != 1 || poll.IsUndisclosed {
		t.Fatalf("poll = %q %+v, ok %v", question, poll, ok)
	}
	if len(poll.Answers) != 2 || poll.Answers[0].Text != "Install it" || poll.Answers[1].ID != "1" {
		t.Fatalf("answers = %+v", poll.Answers)
	}
	question, stable, ok := polls.Parse(json.RawMessage(`{"m.poll":{"kind":"m.undisclosed","max_selections":5,
		"question":{"m.text":[{"body":"Lunch?"}]},"answers":[{"m.id":"a","m.text":[{"mimetype":"text/html","body":"<b>Pizza</b>"},{"body":"Pizza"}]},{"m.id":"b","m.text":[{"body":"Sushi"}]}]}}`))
	if !ok || question != "Lunch?" || !stable.IsUndisclosed || stable.MaxSelections != 2 || stable.Answers[0].Text != "Pizza" {
		t.Fatalf("stable poll = %q %+v, ok %v", question, stable, ok)
	}
	if polls.ResponseAnswers("m.poll.response", json.RawMessage(`{"m.selections":["a"]}`))[0] != "a" {
		t.Fatal("stable response answers not read")
	}
	if _, _, ok = polls.Parse(json.RawMessage(`{"msgtype":"m.text","body":"hi"}`)); ok {
		t.Fatal("a text message parsed as a poll")
	}
}

func TestCountPollVotes(t *testing.T) {
	at := func(second int) jsontime.UnixMilli { return jsontime.UM(time.Unix(int64(second), 0)) }
	vote := func(sender id.UserID, second int, answers ...string) *database.Event {
		content, _ := json.Marshal(map[string]any{event.EventUnstablePollResponse.Type: map[string]any{"answers": answers}})
		return &database.Event{Type: event.EventUnstablePollResponse.Type, Sender: sender, Timestamp: at(second), Content: content}
	}
	end := func(sender id.UserID, second int) *database.Event {
		return &database.Event{Type: event.EventUnstablePollEnd.Type, Sender: sender, Timestamp: at(second), Content: json.RawMessage(`{}`)}
	}
	newPoll := func() *wire.Poll {
		_, poll, _ := polls.Parse(json.RawMessage(duetPoll))
		return &poll
	}
	profiles := map[string]wire.User{"@ann:x": {ID: "@ann:x", FullName: "Ann"}}

	poll := newPoll()
	countPollVotes(poll, []*database.Event{
		vote("@me:x", 1, "0"),
		vote("@ann:x", 2, "1"),
		vote("@me:x", 3, "1", "0"), // Changed vote, trimmed to one choice.
		vote("@bob:x", 4, "9"),     // Unknown answer: not a vote.
		vote("@cat:x", 5, "0"),
		vote("@cat:x", 6),     // Withdrawn.
		end("@stranger:x", 7), // Can't end someone else's poll.
	}, "@duetbot:x", nil, "@me:x", profiles)
	if poll.IsEnded || poll.VoterCount != 2 || poll.Answers[0].VoteCount != 0 || poll.Answers[1].VoteCount != 2 {
		t.Fatalf("poll = %+v", poll)
	}
	if len(poll.MySelections) != 1 || poll.MySelections[0] != "1" {
		t.Fatalf("my selections = %v", poll.MySelections)
	}
	// Latest voter first, with profiles where known.
	if voters := poll.Answers[1].Voters; voters[0].ID != "@me:x" || voters[1].FullName != "Ann" {
		t.Fatalf("voters = %+v", voters)
	}

	poll = newPoll()
	countPollVotes(poll, []*database.Event{
		vote("@ann:x", 1, "0"),
		end("@duetbot:x", 2),
		vote("@me:x", 3, "1"), // After the end: not counted.
	}, "@duetbot:x", nil, "@me:x", profiles)
	if !poll.IsEnded || poll.VoterCount != 1 || len(poll.MySelections) != 0 || poll.Answers[0].VoteCount != 1 {
		t.Fatalf("ended poll = %+v", poll)
	}
}
