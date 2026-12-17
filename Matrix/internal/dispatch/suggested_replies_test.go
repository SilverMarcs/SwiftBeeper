package dispatch

import (
	"encoding/json"
	"testing"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"maunium.net/go/mautrix/event"

	"relay/core/internal/polls"
)

func TestSuggestedReplies(t *testing.T) {
	// Encrypted, as the bridge sends them.
	evt := &database.Event{ID: "$poll", Sender: duetBotID, Type: event.EventEncrypted.Type, DecryptedType: event.EventUnstablePollStart.Type,
		Content: json.RawMessage(`{}`), Decrypted: json.RawMessage(duetPoll), RelationType: event.RelThread, RelatesTo: "$root"}
	if !isSuggestedReplies(evt) || suggestedRepliesTarget(evt) != "$root" {
		t.Fatalf("suggestions not recognized, target %q", suggestedRepliesTarget(evt))
	}
	// Claude's approval requests are ordinary polls.
	approval := *evt
	approval.Sender, approval.RelationType, approval.RelatesTo = duetGhostPrefix+"cagt:beeper.local", "", ""
	if isSuggestedReplies(&approval) {
		t.Fatal("an approval request counted as suggested replies")
	}

	_, poll, _ := polls.Parse(json.RawMessage(duetPoll))
	open := openSuggestedReplies("$poll", &poll)
	if open == nil || open.PollID != "$poll" || open.PickedID != "" || len(open.Options) != 2 || open.Options[1].Text != "Not yet" {
		t.Fatalf("suggestions = %+v", open)
	}
	poll.MySelections = []string{"1"}
	if picked := openSuggestedReplies("$poll", &poll); picked.PickedID != "1" {
		t.Fatalf("picked = %+v", picked)
	}
	poll.IsEnded = true
	if openSuggestedReplies("$poll", &poll) != nil {
		t.Fatal("ended suggestions still show")
	}
	if !capabilitiesForBridge("claude-duet").Threads {
		t.Fatal("Claude Duet replies should go into threads")
	}
}
