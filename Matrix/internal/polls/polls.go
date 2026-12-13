// Package polls reads MSC3381 poll events. Bridges send the unstable event
// types; the stable ones are read too.
package polls

import (
	"encoding/json"
	"slices"
	"strings"

	"github.com/tidwall/gjson"
	"maunium.net/go/mautrix/event"

	"relay/core/internal/wire"
)

var (
	StartType    = event.Type{Type: "m.poll.start", Class: event.MessageEventType}
	ResponseType = event.Type{Type: "m.poll.response", Class: event.MessageEventType}
	EndType      = event.Type{Type: "m.poll.end", Class: event.MessageEventType}

	// StartTypes, ResponseTypes and EndTypes are each kind's unstable and
	// stable event types.
	StartTypes    = []string{event.EventUnstablePollStart.Type, StartType.Type}
	ResponseTypes = []string{event.EventUnstablePollResponse.Type, ResponseType.Type}
	EndTypes      = []string{event.EventUnstablePollEnd.Type, EndType.Type}

	unstableStartKey = gjson.Escape(event.EventUnstablePollStart.Type)
)

func IsStart(evtType string) bool    { return slices.Contains(StartTypes, evtType) }
func IsResponse(evtType string) bool { return slices.Contains(ResponseTypes, evtType) }
func IsEnd(evtType string) bool      { return slices.Contains(EndTypes, evtType) }

// Parse reads a poll start's question and options, without votes. ok is
// false when the content isn't a usable poll.
func Parse(content json.RawMessage) (question string, poll wire.Poll, ok bool) {
	block := gjson.GetBytes(content, unstableStartKey)
	undisclosedKind := "org.matrix.msc3381.poll.undisclosed"
	idKey := "id"
	if !block.IsObject() {
		block = gjson.GetBytes(content, gjson.Escape("m.poll"))
		undisclosedKind = "m.undisclosed"
		idKey = gjson.Escape("m.id")
	}
	if !block.IsObject() {
		return "", poll, false
	}
	poll.IsUndisclosed = block.Get("kind").String() == undisclosedKind
	seen := make(map[string]bool)
	for _, answer := range block.Get("answers").Array() {
		answerID := answer.Get(idKey).String()
		if answerID == "" || seen[answerID] {
			continue
		}
		seen[answerID] = true
		poll.Answers = append(poll.Answers, wire.PollAnswer{ID: answerID, Text: text(answer), Voters: []wire.User{}})
	}
	if len(poll.Answers) == 0 {
		return "", poll, false
	}
	poll.MaxSelections = min(max(int(block.Get("max_selections").Int()), 1), len(poll.Answers))
	poll.MySelections = []string{}
	return text(block.Get("question")), poll, true
}

// Summary is a poll's one-line preview, for notifications.
func Summary(content json.RawMessage) string {
	if question, _, ok := Parse(content); ok && question != "" {
		return "📊 " + question
	}
	return "📊 Poll"
}

// ResponseAnswers is the answer IDs a response picks.
func ResponseAnswers(evtType string, content json.RawMessage) []string {
	if evtType == ResponseType.Type {
		var stable struct {
			Selections []string `json:"m.selections"`
		}
		_ = json.Unmarshal(content, &stable)
		return stable.Selections
	}
	var unstable event.PollResponseEventContent
	_ = json.Unmarshal(content, &unstable)
	return unstable.Response.Answers
}

// text is the plain text of an MSC1767 text block, in any of the shapes
// clients send: a plain string, or a list of representations.
func text(block gjson.Result) string {
	for _, key := range []string{"org.matrix.msc1767.text", "m.text", "body", "org.matrix.msc1767.message"} {
		value := block.Get(gjson.Escape(key))
		if value.Type == gjson.String {
			return strings.TrimSpace(value.String())
		}
		for _, representation := range value.Array() {
			if mimetype := representation.Get("mimetype").String(); mimetype == "" || mimetype == "text/plain" {
				return strings.TrimSpace(representation.Get("body").String())
			}
		}
	}
	return ""
}
