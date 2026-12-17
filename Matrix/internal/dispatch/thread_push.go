package dispatch

import (
	"context"
	"errors"
	"net/http"
	"reflect"
	"slices"
	"strings"
	"sync"
	"time"

	"go.mau.fi/gomuks/pkg/hicli"
	"go.mau.fi/gomuks/pkg/hicli/jsoncmd"
	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
	"maunium.net/go/mautrix/pushrules"

	"relay/core/internal/notifications"
)

// Slack thread replies notify the way Slack's own app does: only in a thread
// you started, one you replied in, or one that mentions you. Push rules carry
// this, so the homeserver decides once for every device. They follow the
// mention rule in this order:
//
//	started → @channel/@here → one rule per followed thread → silence
//
// Override rules precede room rules, so a followed thread also notifies in a
// muted chat. The extension checks exceptions independently from the event IDs.
const (
	// RelayRulePrefix starts the ID of every push rule Relay manages.
	RelayRulePrefix         = notifications.RulePrefix
	mentionRuleID           = RelayRulePrefix + "mention"
	threadStartedRuleID     = RelayRulePrefix + "thread_started"
	threadRoomMentionRuleID = RelayRulePrefix + "thread_room_mention"
	// gomuks keeps replies this rule silences out of unread counts and sorting.
	threadSilenceRuleID      = hicli.QuietThreadRuleID
	suggestionsSilenceRuleID = hicli.QuietSuggestionsRuleID
	// When a followed thread was last active, in Unix milliseconds. Kept in
	// the rule so every device prunes the same threads.
	threadActiveTweak = pushrules.PushActionTweak(RelayRulePrefix + "thread_active")
	slackGhostPattern = notifications.SlackSenderPrefix + "*"
	relatesToTypeKey  = `content.m\.relates_to.rel_type`
	relatesToEventKey = `content.m\.relates_to.event_id`
	// A thread quiet for this long is no longer followed.
	threadFollowWindow = 14 * 24 * time.Hour
	// A followed thread's activity time is rewritten at most this often.
	threadRenewInterval = 24 * time.Hour
	threadPruneInterval = 6 * time.Hour
)

// threadFollows serializes this process's thread rule writes. The followed
// set itself is read from the synced push rules.
type threadFollows struct {
	mu sync.Mutex
	// Activity this process wrote since rules were last read, so a reply
	// arriving before sync echoes the write doesn't write it again.
	written   map[id.EventID]int64
	rules     *pushrules.PushRuleset
	lastPrune time.Time
}

type threadActivity struct {
	roomID id.RoomID
	rootID id.EventID
	at     int64
	mine   bool
}

// ConfigurePushRules reconciles the account's overrides and recent Slack activity.
// The same rules are evaluated locally for unread counts and room ordering.
func (s *Dispatcher) ConfigurePushRules(ctx context.Context) error {
	cli := s.rt.Client()
	if cli == nil || cli.Account == nil {
		return errors.New("a logged-in Matrix session is required")
	}
	s.threads.mu.Lock()
	defer s.threads.mu.Unlock()
	me := cli.Account.UserID
	rules, err := cli.Client.GetPushRules(ctx)
	if err != nil {
		return err
	}
	if err = ensureOverrides(ctx, cli.Client, rules, me); err != nil {
		return err
	}
	activity, err := s.recentThreadReplies(ctx, me)
	if err != nil {
		return err
	}
	return s.applyThreadActivity(ctx, rules, activity, true)
}

// observeThreadActivity follows threads you reply in and renews followed
// threads as they move, from any client's events in a sync.
func (s *Dispatcher) observeThreadActivity(syncComplete *jsoncmd.SyncComplete) {
	cli := s.rt.Client()
	if cli == nil || cli.Account == nil {
		return
	}
	cutoff := time.Now().Add(-threadFollowWindow).UnixMilli()
	var activity []threadActivity
	for _, room := range syncComplete.Rooms {
		if room == nil {
			continue
		}
		for _, evt := range room.Events {
			if evt == nil || evt.RelationType != event.RelThread || evt.RelatesTo == "" || evt.Timestamp.UnixMilli() < cutoff {
				continue
			}
			activity = append(activity, threadActivity{
				roomID: evt.RoomID, rootID: evt.RelatesTo, at: evt.Timestamp.UnixMilli(), mine: evt.Sender == cli.Account.UserID,
			})
		}
	}
	s.threads.mu.Lock()
	prune := time.Since(s.threads.lastPrune) > threadPruneInterval
	s.threads.mu.Unlock()
	if len(activity) == 0 && !prune {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		s.threads.mu.Lock()
		defer s.threads.mu.Unlock()
		if rules := cli.PushRules.Load(); rules != nil {
			_ = s.applyThreadActivity(ctx, rules, activity, prune)
		}
	}()
}

// applyThreadActivity follows or renews threads for activity and, when prune
// is set, stops following quiet ones. The caller holds s.threads.mu.
func (s *Dispatcher) applyThreadActivity(ctx context.Context, rules *pushrules.PushRuleset, activity []threadActivity, prune bool) error {
	cli := s.rt.Client()
	if rules != s.threads.rules {
		s.threads.rules, s.threads.written = rules, make(map[id.EventID]int64)
	}
	followed, configured := followedThreads(rules)
	// The rules written before the silence rule exists would land after it.
	if !configured {
		return nil
	}
	for root, at := range s.threads.written {
		followed[root] = max(followed[root], at)
	}
	var errs []error
	for _, act := range activity {
		current, ok := followed[act.rootID]
		if !ok && (!act.mine || !s.isFollowable(ctx, act.roomID, act.rootID)) {
			continue
		}
		if ok && act.at < current+threadRenewInterval.Milliseconds() {
			continue
		}
		if err := putThreadFollow(ctx, cli.Client, act.rootID, act.at); err != nil {
			errs = append(errs, err)
			continue
		}
		followed[act.rootID], s.threads.written[act.rootID] = act.at, act.at
	}
	if prune {
		cutoff := time.Now().Add(-threadFollowWindow).UnixMilli()
		for root, at := range followed {
			if at >= cutoff {
				continue
			}
			err := cli.Client.DeletePushRule(ctx, "global", pushrules.OverrideRule, notifications.ThreadFollowRuleID(root))
			if err != nil && !errors.Is(err, mautrix.MNotFound) {
				errs = append(errs, err)
				continue
			}
			delete(s.threads.written, root)
		}
		if len(errs) == 0 {
			s.threads.lastPrune = time.Now()
		}
	}
	return errors.Join(errs...)
}

// recentThreadReplies lists Slack threads you replied in within the follow
// window, each with its latest reply, so a launch catches up on any sync whose
// events this process didn't see. Threads you started need no follow rule.
func (s *Dispatcher) recentThreadReplies(ctx context.Context, me id.UserID) ([]threadActivity, error) {
	cli := s.rt.Client()
	rows, err := cli.DB.Query(ctx, `
		SELECT mine.room_id, mine.relates_to, MAX(t.timestamp)
		FROM (SELECT DISTINCT room_id, relates_to FROM event
			WHERE relation_type='m.thread' AND sender=? AND timestamp>?) mine
		JOIN event t ON t.room_id=mine.room_id AND t.relates_to=mine.relates_to AND t.relation_type='m.thread'
		WHERE `+slackRoomSQL("mine.room_id")+`
			AND NOT EXISTS (SELECT 1 FROM event root WHERE root.event_id=mine.relates_to AND root.sender=?)
		GROUP BY mine.room_id, mine.relates_to`,
		me, time.Now().Add(-threadFollowWindow).UnixMilli(), me)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var activity []threadActivity
	for rows.Next() {
		var act threadActivity
		if err = rows.Scan(&act.roomID, &act.rootID, &act.at); err != nil {
			return nil, err
		}
		act.mine = true
		activity = append(activity, act)
	}
	return activity, rows.Err()
}

// slackRoomSQL matches a room with a Slack ghost among its members.
func slackRoomSQL(roomColumn string) string {
	return `EXISTS (SELECT 1 FROM current_state cs WHERE cs.room_id=` + roomColumn +
		` AND cs.event_type='m.room.member' AND cs.state_key >= '@slackgo_' AND cs.state_key < '@slackgo` + "`" + `')`
}

// isFollowable reports whether a thread you replied in needs a follow rule:
// it is in a Slack chat and, as far as this device knows, you didn't start it.
func (s *Dispatcher) isFollowable(ctx context.Context, roomID id.RoomID, root id.EventID) bool {
	cli := s.rt.Client()
	var found int
	err := cli.DB.QueryRow(ctx, `SELECT 1 WHERE `+slackRoomSQL("?")+`
		AND NOT EXISTS (SELECT 1 FROM event WHERE event_id=? AND sender=?)`, roomID, root, cli.Account.UserID).Scan(&found)
	return err == nil
}

// Keep the personal exception ahead of Slack silence, including when the
// homeserver's default mention rule comes after all custom overrides.
func fixedOverrides(me id.UserID) pushrules.PushRuleArray {
	mention := &pushrules.PushCondition{Kind: pushrules.KindEventPropertyContains,
		Key: `content.m\.mentions.user_ids`, Value: string(me)}
	highlight := &pushrules.PushAction{Action: pushrules.ActionSetTweak, Tweak: pushrules.TweakHighlight, Value: true}
	return pushrules.PushRuleArray{
		{RuleID: mentionRuleID, Conditions: []*pushrules.PushCondition{mention}, Actions: append(notifyActions(), highlight)},
		{RuleID: threadStartedRuleID, Conditions: startedConditions(me), Actions: notifyActions()},
		{RuleID: threadRoomMentionRuleID, Conditions: roomMentionConditions(), Actions: notifyActions()},
		{RuleID: suggestionsSilenceRuleID, Conditions: suggestionsConditions(), Actions: pushrules.PushActionArray{}},
		{RuleID: threadSilenceRuleID, Conditions: silenceConditions(), Actions: pushrules.PushActionArray{}},
	}
}

// Reconcile a private GET response in one pass. Only Relay's fixed rules
// are written. Leave other clients' overrides and the master switch alone.
func ensureOverrides(ctx context.Context, cli *mautrix.Client, rules *pushrules.PushRuleset, me id.UserID) error {
	after := -1
	for _, want := range fixedOverrides(me) {
		want.Type, want.Enabled = pushrules.OverrideRule, true
		at := -1
		for i, rule := range rules.Override {
			if rule.RuleID == want.RuleID {
				at = i
			}
			if rule.RuleID == ".m.rule.master" ||
				(want.RuleID == threadSilenceRuleID && strings.HasPrefix(rule.RuleID, notifications.ThreadFollowPrefix)) {
				after = max(after, i)
			}
		}
		var current *pushrules.PushRule
		if at >= 0 {
			current = rules.Override[at]
		}
		// Unpositioned PUTs can promote even an existing rule to the top.
		// Use the same ordering for repairs and inserts without deleting a
		// live exception between requests.
		write := current == nil || at <= after || (want.RuleID == mentionRuleID && at != after+1) ||
			!reflect.DeepEqual(current.Conditions, want.Conditions) || !reflect.DeepEqual(current.Actions, want.Actions)
		if write {
			query := map[string]string{}
			if want.RuleID != mentionRuleID {
				query["after"] = rules.Override[after].RuleID
			} else if at > after+1 && !rules.Override[after+1].Default {
				query["before"] = rules.Override[after+1].RuleID
			}
			if err := putOverride(ctx, cli, want, query); err != nil {
				return err
			}
		}
		if current != nil && !current.Enabled {
			url := cli.BuildClientURL("v3", "pushrules", "global", "override", want.RuleID, "enabled")
			if _, err := cli.MakeRequest(ctx, http.MethodPut, url, map[string]bool{"enabled": true}, nil); err != nil {
				return err
			}
		}
		if !write {
			rules.Override[at], after = want, at
			continue
		}
		if current != nil {
			rules.Override = slices.Delete(rules.Override, at, at+1)
			if at <= after {
				after--
			}
		}
		after++
		rules.Override = slices.Insert(rules.Override, after, want)
	}
	return nil
}

func putOverride(ctx context.Context, cli *mautrix.Client, rule *pushrules.PushRule, query map[string]string) error {
	url := cli.BuildURLWithQuery(mautrix.ClientURLPath{"v3", "pushrules", "global", "override", rule.RuleID}, query)
	_, err := cli.MakeRequest(ctx, http.MethodPut, url, map[string]any{"conditions": rule.Conditions, "actions": rule.Actions}, nil)
	return err
}

// A Slack ghost's reply in a thread whose first message you sent.
func startedConditions(me id.UserID) []*pushrules.PushCondition {
	return []*pushrules.PushCondition{
		{Kind: pushrules.KindEventMatch, Key: "sender", Pattern: slackGhostPattern},
		{Kind: pushrules.KindUnstableRelatedEventMatch, RelType: event.RelThread, Key: "sender", Pattern: string(me)},
	}
}

// A Slack ghost's @channel or @here in a thread, which notifies like one in
// the channel itself. Slack ghosts lack Matrix's @room power level, so the
// default room-mention rule wouldn't match them.
func roomMentionConditions() []*pushrules.PushCondition {
	return []*pushrules.PushCondition{
		{Kind: pushrules.KindEventMatch, Key: "sender", Pattern: slackGhostPattern},
		{Kind: pushrules.KindEventMatch, Key: relatesToTypeKey, Pattern: string(event.RelThread)},
		{Kind: pushrules.KindEventPropertyIs, Key: `content.m\.mentions.room`, Value: true},
	}
}

// Any Slack ghost's thread reply that no earlier rule let through. The thread
// relation is unencrypted, so this matches encrypted replies too.
func silenceConditions() []*pushrules.PushCondition {
	return []*pushrules.PushCondition{
		{Kind: pushrules.KindEventMatch, Key: "sender", Pattern: slackGhostPattern},
		{Kind: pushrules.KindEventMatch, Key: relatesToTypeKey, Pattern: string(event.RelThread)},
	}
}

// The Claude Duet bridge bot's thread messages: suggested replies. Claude's
// approval requests come from its ghost and still notify. This only silences
// the bot, so its place among the Slack rules doesn't matter.
func suggestionsConditions() []*pushrules.PushCondition {
	return []*pushrules.PushCondition{
		{Kind: pushrules.KindEventMatch, Key: "sender", Pattern: string(duetBotID)},
		{Kind: pushrules.KindEventMatch, Key: relatesToTypeKey, Pattern: string(event.RelThread)},
	}
}

func notifyActions() pushrules.PushActionArray {
	return pushrules.PushActionArray{
		{Action: pushrules.ActionNotify},
		{Action: pushrules.ActionSetTweak, Tweak: pushrules.TweakSound, Value: "default"},
	}
}

// Only the activity timestamp is shared between clients for pruning.
// The gateway never needs to know why this event matched.
func putThreadFollow(ctx context.Context, cli *mautrix.Client, root id.EventID, activeAt int64) error {
	return putOverride(ctx, cli, &pushrules.PushRule{
		RuleID:     notifications.ThreadFollowRuleID(root),
		Conditions: notifications.ThreadFollowConditions(root),
		Actions:    append(notifyActions(), &pushrules.PushAction{Action: pushrules.ActionSetTweak, Tweak: threadActiveTweak, Value: activeAt}),
	}, map[string]string{"before": threadSilenceRuleID})
}

// followedThreads reads each followed thread's root and last activity, and
// whether the silence rule that follow rules precede exists.
func followedThreads(rules *pushrules.PushRuleset) (map[id.EventID]int64, bool) {
	followed := make(map[id.EventID]int64)
	configured := false
	for _, rule := range rules.Override {
		if rule == nil {
			continue
		}
		if rule.RuleID == threadSilenceRuleID {
			configured = true
		}
		if !strings.HasPrefix(rule.RuleID, notifications.ThreadFollowPrefix) {
			continue
		}
		var root id.EventID
		for _, cond := range rule.Conditions {
			if cond != nil && cond.Key == relatesToEventKey {
				root = id.EventID(cond.Pattern)
			}
		}
		var at int64
		for _, action := range rule.Actions {
			if action != nil && action.Tweak == threadActiveTweak {
				if value, ok := action.Value.(float64); ok {
					at = int64(value)
				}
			}
		}
		if root != "" {
			followed[root] = at
		}
	}
	return followed, configured
}
