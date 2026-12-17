package notifications

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"reflect"
	"slices"
	"strings"
	"time"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
	"maunium.net/go/mautrix/pushrules"
)

const (
	RulePrefix         = "com.silvermarcs.relay."
	ThreadFollowPrefix = RulePrefix + "thread."
	SlackSenderPrefix  = "@slackgo_"
)

// ThreadFollowRuleID is shared by the app writing a follow and the extension
// checking it. Event IDs can contain characters unsuitable for a rule ID.
func ThreadFollowRuleID(root id.EventID) string {
	sum := sha256.Sum256([]byte(root))
	return ThreadFollowPrefix + hex.EncodeToString(sum[:12])
}

// ThreadFollowConditions defines exactly which replies can bypass a mute.
func ThreadFollowConditions(root id.EventID) []*pushrules.PushCondition {
	return []*pushrules.PushCondition{
		{Kind: pushrules.KindEventMatch, Key: `content.m\.relates_to.rel_type`, Pattern: string(event.RelThread)},
		{Kind: pushrules.KindEventMatch, Key: `content.m\.relates_to.event_id`, Pattern: string(root)},
	}
}

// Only a thread in a blocked room needs extra checks. The author of the root
// is immutable. Read the exact follow rule live so a reply on another device
// takes effect even while this device's main app is suspended.
func threadException(ctx context.Context, cli *mautrix.Client, store cache, req Request, evt *event.Event, root id.EventID) bool {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	if strings.HasPrefix(evt.Sender.String(), SlackSenderPrefix) {
		author := metadata(store, "thread-authors", req.RoomID.String()+"\x00"+root.String(), func(out *id.UserID) error {
			first, err := cli.GetEvent(ctx, req.RoomID, root)
			if err != nil {
				return err
			}
			if first == nil || first.ID != root || (first.RoomID != "" && first.RoomID != req.RoomID) {
				return errors.New("thread root mismatch")
			}
			*out = first.Sender
			return nil
		})
		if author == req.UserID && author != "" {
			return true
		}
		// The room-wide mention rule precedes follows, but follows the
		// started-thread rule. A channel mention alone never bypasses a mute.
		if mentions, ok := evt.Content.Raw["m.mentions"].(map[string]any); ok && mentions["room"] == true {
			return false
		}
	}
	ruleID := ThreadFollowRuleID(root)
	rule, err := cli.GetPushRule(ctx, "global", pushrules.OverrideRule, ruleID)
	return err == nil && rule != nil && rule.Enabled && rule.RuleID == ruleID &&
		reflect.DeepEqual(rule.Conditions, ThreadFollowConditions(root)) &&
		slices.ContainsFunc(rule.Actions, func(action *pushrules.PushAction) bool {
			return action != nil && action.Action == pushrules.ActionNotify
		})
}
