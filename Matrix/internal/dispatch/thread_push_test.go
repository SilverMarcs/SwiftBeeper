package dispatch

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path"
	"strings"
	"sync/atomic"
	"testing"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
	"maunium.net/go/mautrix/pushrules"

	"relay/core/internal/notifications"
)

type pushTestRoom struct{}

func (pushTestRoom) GetOwnDisplayname() string { return "Me" }
func (pushTestRoom) GetMemberCount() int       { return 5 }
func (pushTestRoom) GetEvent(root id.EventID) *event.Event {
	if root == "$mine" {
		return &event.Event{Sender: "@me:test"}
	}
	return nil
}

func TestRelayOverrides(t *testing.T) {
	const me = "@me:test"
	var writes atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writes.Add(1)
		if !strings.HasPrefix(path.Base(r.URL.Path), RelayRulePrefix) || r.Method != http.MethodPut {
			t.Errorf("unexpected rule change: %s %s", r.Method, r.URL)
		}
		if path.Base(r.URL.Path) == threadStartedRuleID && r.URL.Query().Get("after") != mentionRuleID {
			t.Errorf("repaired thread rule needs explicit priority: %s", r.URL)
		}
		var rule pushrules.PushRule
		if err := json.NewDecoder(r.Body).Decode(&rule); err != nil {
			t.Error(err)
		}
		for _, a := range rule.Actions {
			if strings.HasPrefix(string(a.Tweak), RelayRulePrefix) {
				t.Errorf("unexpected gateway tweak %s", a.Tweak)
			}
		}
		fmt.Fprint(w, "{}")
	}))
	defer server.Close()
	cli, err := mautrix.NewClient(server.URL, me, "test")
	if err != nil {
		t.Fatal(err)
	}
	// Upgrade an existing account with a followed thread and a legacy
	// personal mention tweak. Never remove another client's rules.
	legacy, started := fixedOverrides(me)[0], fixedOverrides(me)[1]
	started.Enabled = true
	started.Actions = append(started.Actions, &pushrules.PushAction{Action: pushrules.ActionSetTweak, Tweak: RelayRulePrefix + "thread", Value: "started"})
	legacy.Enabled = true
	legacy.Actions = append(legacy.Actions, &pushrules.PushAction{Action: pushrules.ActionSetTweak, Tweak: mentionRuleID, Value: true})
	master := &pushrules.PushRule{RuleID: ".m.rule.master", Type: pushrules.OverrideRule}
	follow := &pushrules.PushRule{RuleID: notifications.ThreadFollowRuleID("$follow"), Type: pushrules.OverrideRule, Enabled: true,
		Conditions: notifications.ThreadFollowConditions("$follow"), Actions: notifyActions()}
	mute := &pushrules.PushRule{RuleID: "!room:test", Type: pushrules.RoomRule, Enabled: true}
	rules := &pushrules.PushRuleset{Override: pushrules.PushRuleArray{master, legacy, started, follow, {RuleID: "another.client"}},
		Room: pushrules.PushRuleArray{mute}.SetTypeAndMap(pushrules.RoomRule)}
	for range 2 {
		if err = ensureOverrides(context.Background(), cli, rules, me); err != nil {
			t.Fatal(err)
		}
		if writes.Load() != 5 {
			t.Fatalf("expected five total writes including migration, got %d", writes.Load())
		}
	}
	// Only the bot's thread polls are suggestions. Approval requests
	// from the Claude Duet ghost should still reach the regular rules.
	var suggestion event.Event
	if err := json.Unmarshal([]byte(`{"type":"m.room.encrypted","content":{"m.relates_to":{"rel_type":"m.thread","event_id":"$root"}}}`), &suggestion); err != nil {
		t.Fatal(err)
	}
	suggestion.Sender = duetBotID
	if got := rules.GetMatchingRule(pushTestRoom{}, &suggestion); got == nil || got.RuleID != suggestionsSilenceRuleID || got.Actions.Should().Notify {
		t.Errorf("Duet suggestion was not silenced: %+v", got)
	}
	suggestion.Sender = duetGhostPrefix + "cagt:beeper.local"
	if got := rules.GetMatchingRule(pushTestRoom{}, &suggestion); got != nil {
		t.Errorf("Duet approval intercepted by %s", got.RuleID)
	}
	for _, tc := range []struct {
		root, extra, rule string
		notify            bool
	}{
		{"", "", mute.RuleID, false},
		{"$mine", "", threadStartedRuleID, true},
		{"$follow", "", follow.RuleID, true},
		{"$quiet", "", threadSilenceRuleID, false},
		{"$quiet", `,"m.mentions":{"user_ids":["@me:test"]}`, mentionRuleID, true},
		{"$quiet", `,"m.mentions":{"room":true}`, threadRoomMentionRuleID, true},
	} {
		var evt event.Event
		raw := fmt.Sprintf(`{"room_id":"!room:test","sender":"@slackgo_other:test","type":"m.room.encrypted","content":{"m.relates_to":{"rel_type":"m.thread","event_id":%q}%s}}`, tc.root, tc.extra)
		if tc.root == "" {
			raw = `{"room_id":"!room:test","sender":"@slackgo_other:test","type":"m.room.encrypted","content":{}}`
		}
		if err = json.Unmarshal([]byte(raw), &evt); err != nil {
			t.Fatal(err)
		}
		got := rules.GetMatchingRule(pushTestRoom{}, &evt)
		if got == nil || got.RuleID != tc.rule || got.Actions.Should().Notify != tc.notify {
			t.Errorf("want %s for %s, got %+v", tc.rule, raw, got)
		}
		master.Enabled = true
		if rules.GetMatchingRule(pushTestRoom{}, &evt) != master {
			t.Error("master switch overridden")
		}
		master.Enabled = false
	}
}
