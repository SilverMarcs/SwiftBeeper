package notifications

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path"
	"strings"
	"sync/atomic"
	"testing"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/id"
	"maunium.net/go/mautrix/pushrules"
)

func TestNotificationFiltering(t *testing.T) {
	req := Request{Credentials: Credentials{UserID: "@me:test"}, RoomID: "!room:test"}
	for _, tc := range []struct {
		typ, content      string
		suppress, mention bool
	}{
		{"m.room.message", `{"msgtype":"m.text","body":"hello","m.mentions":{"user_ids":["@me:test"]}}`, false, true},
		{"m.room.message", `{"msgtype":"m.text","body":"@here","m.mentions":{"room":true}}`, false, false},
		{"m.room.message", `{"m.relates_to":{"rel_type":"m.replace","event_id":"$old"}}`, true, false},
		{"m.room.redaction", `{}`, true, false},
	} {
		var decision Decision
		err := decision.readMetadata([]byte(tc.content), req.UserID)
		if err == nil {
			_, _, err = notificationBody(context.Background(), nil, req, "@other:test", tc.typ, []byte(tc.content))
		}
		if (err != nil && !errors.Is(err, ErrSuppressed)) || errors.Is(err, ErrSuppressed) != tc.suppress ||
			decision.MentionsMe != tc.mention {
			t.Errorf("unexpected decision for %s %s: %v", tc.typ, tc.content, err)
		}
	}
}

func TestBridgedAuthorPrefix(t *testing.T) {
	content := []byte(`{"msgtype":"m.text","body":"Alice: hello","com.beeper.per_message_profile":{"displayname":"Alice","has_fallback":true}}`)
	for quoted, want := range map[bool]string{false: "Alice: hello", true: "hello"} {
		if got, err := messageBody("m.room.message", content, quoted); err != nil || got != want {
			t.Errorf("quoted=%t: got %q, %v, want %q", quoted, got, err, want)
		}
	}
}

func TestReactionNotification(t *testing.T) {
	req := Request{Credentials: Credentials{UserID: "@me:test"}, RoomID: "!room:test"}
	const fallback = "Reacted 👍 to your message"
	for _, tc := range []struct {
		name, original, want string
	}{
		{"text", `"type":"m.room.message","content":{"msgtype":"m.text","body":"**Good**\nidea!"}`, "Reacted 👍 to “Good idea!”"},
		{"reply", `"type":"m.room.message","content":{"msgtype":"m.text","body":"> <@other:test> hidden\n\nYes","format":"org.matrix.custom.html","formatted_body":"<mx-reply>hidden</mx-reply>Yes","m.relates_to":{"m.in_reply_to":{"event_id":"$older"}}}`, "Reacted 👍 to “Yes”"},
		{"photo", `"type":"m.room.message","content":{"msgtype":"m.image","body":"IMG_1045.jpg"}`, "Reacted 👍 to “📷 Photo”"},
		{"video", `"type":"m.room.message","content":{"msgtype":"m.video","body":"The beach","filename":"vid.mp4"}`, "Reacted 👍 to “🎥 The beach”"},
		{"sticker", `"type":"m.sticker","content":{"body":"🥳"}`, "Reacted 👍 to “🥳 Sticker”"},
		{"poll", `"type":"m.poll.start","content":{"m.poll":{"question":{"m.text":"When?"},"answers":[{"m.id":"a","m.text":"Now"}]}}`, "Reacted 👍 to “📊 When?”"},
		{"empty", `"type":"m.room.message","content":{}`, fallback},
		{"redacted", `"type":"m.room.message","unsigned":{"redacted_because":{}},"content":{"body":"secret"}`, fallback},
		{"edited", `"type":"m.room.message","unsigned":{"m.relations":{"m.replace":{"event_id":"$edit"}}},"content":{"body":"old"}`, fallback},
		{"wrong room", `"type":"m.room.message","room_id":"!other:test","content":{"body":"secret"}`, ""},
		{"other author", `"type":"m.room.message","content":{"body":"secret"}`, ""},
		{"offline", "", ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if tc.original == "" {
					http.Error(w, "offline", http.StatusBadGateway)
					return
				}
				author := req.UserID
				if tc.name == "other author" {
					author = "@someone:test"
				}
				fmt.Fprintf(w, `{"event_id":"$original","sender":%q,%s}`, author, tc.original)
			}))
			defer server.Close()
			cli, err := mautrix.NewClient(server.URL, req.UserID, "test")
			if err != nil {
				t.Fatal(err)
			}
			body := []byte(`{"m.relates_to":{"rel_type":"m.annotation","event_id":"$original","key":"👍"}}`)
			got, target, err := notificationBody(context.Background(), cli, req, "@other:test", "m.reaction", body)
			switch {
			case tc.original == "":
				if err == nil || errors.Is(err, ErrSuppressed) {
					t.Fatalf("expected fallback, got %v", err)
				}
			case tc.want == "":
				if !errors.Is(err, ErrSuppressed) {
					t.Fatalf("expected suppression, got %v", err)
				}
			case err != nil || target != "$original" || got != tc.want:
				t.Fatalf("got %q %s %v, want %q", got, target, err, tc.want)
			}
		})
	}
}

func TestBlockedThreadDecisions(t *testing.T) {
	// No key is available. Only an explicit exception may deliver the
	// original alert. No sender, room or avatar lookups are necessary.
	var following atomic.Bool
	following.Store(true)
	ruleID := ThreadFollowRuleID("$other")
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch path.Base(r.URL.Path) {
		case "$mine":
			fmt.Fprint(w, `{"event_id":"$mine","sender":"@me:test"}`)
		case "$other":
			fmt.Fprint(w, `{"event_id":"$other","sender":"@someone:test"}`)
		case ruleID:
			json.NewEncoder(w).Encode(pushrules.PushRule{Enabled: following.Load(), RuleID: ruleID,
				Conditions: ThreadFollowConditions("$other"), Actions: pushrules.PushActionArray{{Action: pushrules.ActionNotify}}})
		case "$started", "$followed", "$channel", "$mention":
			msg := path.Base(r.URL.Path)
			root, extra := "$other", ""
			switch msg {
			case "$started":
				root = "$mine"
			case "$channel":
				extra = `,"m.mentions":{"room":true}`
			case "$mention":
				extra = `,"m.mentions":{"user_ids":["@me:test"]}`
			}
			fmt.Fprintf(w, `{"event_id":%q,"sender":"@slackgo_alice:test","type":"m.room.encrypted","content":{"algorithm":"m.megolm.v1.aes-sha2","m.relates_to":{"rel_type":"m.thread","event_id":%q}%s}}`, msg, root, extra)
		default:
			t.Errorf("unexpected request %s", r.URL.Path)
			w.WriteHeader(404)
		}
	}))
	defer server.Close()
	original := httpClient
	httpClient = server.Client()
	defer func() { httpClient = original }()
	req := Request{Credentials: Credentials{Homeserver: server.URL, UserID: "@me:test", AccessToken: "test"}, RoomID: "!room:test", RoomBlocked: true, CacheDirectory: t.TempDir()}
	for _, tc := range []struct {
		event   id.EventID
		root    id.EventID
		mention bool
	}{
		{"$started", "$mine", false},
		{"$followed", "$other", false},
		{"$channel", "", false},
		{"$mention", "$other", true},
		{"$followed", "", false}, // Now disabled on another device.
	} {
		if tc.event == "$followed" && tc.root == "" {
			following.Store(false)
		}
		req.EventID = tc.event
		d, err := Fetch(context.Background(), req)
		if tc.root == "" {
			if !errors.Is(err, ErrSuppressed) {
				t.Errorf("expected silence for %s: %+v %v", tc.event, d, err)
			}
		} else if err != nil || d == nil || d.Preview != nil || d.ThreadRootID != tc.root || d.MentionsMe != tc.mention || d.FollowedThread == tc.mention {
			t.Errorf("wrong exception for %s: %+v %v", tc.event, d, err)
		}
	}
}

func TestEditSuppressedBeforePreview(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		typ := path.Base(r.URL.Path)
		if !strings.Contains(r.URL.Path, "/event/") {
			http.NotFound(w, r)
			return
		}
		fmt.Fprintf(w, `{"event_id":%q,"sender":"@alice:test","type":%q,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$old"},"m.mentions":{"user_ids":["@me:test"]}}}`, typ, typ)
	}))
	defer server.Close()
	original := httpClient
	httpClient = server.Client()
	defer func() { httpClient = original }()
	req := Request{Credentials: Credentials{Homeserver: server.URL, UserID: "@me:test", AccessToken: "test"}, RoomID: "!room:test"}
	for _, typ := range []id.EventID{"m.room.encrypted", "m.poll.start"} {
		req.EventID = typ
		for _, blocked := range []bool{false, true} {
			req.RoomBlocked = blocked
			if _, err := Fetch(context.Background(), req); !errors.Is(err, ErrSuppressed) {
				t.Errorf("edit %s blocked=%t: expected silence, got %v", typ, req.RoomBlocked, err)
			}
		}
	}
}

func TestWorkspaceAvatar(t *testing.T) {
	for _, tc := range []struct {
		name, roomName, roomAvatar, want string
		direct, reaction                 bool
	}{
		{"channel", "#bugs", "", "workspace", false, false},
		{"custom", "#bugs", "mxc://test/channel", "channel", false, false},
		{"missing photo", "#bugs", "mxc://test/gone", "workspace", false, false},
		{"direct", "#bugs", "", "sender", true, false},
		{"reaction with missing portrait", "#bugs", "mxc://test/channel", "channel", false, true},
		{"reaction with workspace fallback", "#bugs", "", "workspace", false, true},
		{"unnamed group reaction", "", "mxc://test/group", "group", false, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch {
				case strings.HasSuffix(r.URL.Path, "/event/$original"):
					fmt.Fprint(w, `{"event_id":"$original","sender":"@me:test","type":"m.room.message","content":{"msgtype":"m.text","body":"hello"}}`)
				case tc.reaction && strings.HasSuffix(r.URL.Path, "/event/$msg"):
					fmt.Fprint(w, `{"event_id":"$msg","sender":"@slackgo_user:test","type":"m.reaction","content":{"m.relates_to":{"rel_type":"m.annotation","event_id":"$original","key":"👍"}}}`)
				case strings.Contains(r.URL.Path, "/event/"):
					fmt.Fprint(w, `{"event_id":"$msg","sender":"@slackgo_user:test","type":"m.room.message","content":{"msgtype":"m.text","body":"hello"}}`)
				case strings.Contains(r.URL.Path, "/m.room.name"):
					fmt.Fprintf(w, `{"name":%q}`, tc.roomName)
				case strings.HasSuffix(r.URL.Path, "/m.room.member/@slackgo_user:test"):
					fmt.Fprint(w, `{"displayname":"Jasper","avatar_url":"mxc://test/gone"}`)
				case strings.Contains(r.URL.Path, "/m.room.member"):
					fmt.Fprintf(w, `{"is_direct":%t}`, tc.direct)
				case strings.Contains(r.URL.Path, "/m.room.avatar"):
					fmt.Fprintf(w, `{"url":%q}`, tc.roomAvatar)
				case strings.Contains(r.URL.Path, "/profile/"):
					fmt.Fprint(w, `{"displayname":"Jasper","avatar_url":"mxc://test/sender"}`)
				case strings.Contains(r.URL.Path, "/joined_members"):
					fmt.Fprint(w, `{"joined":{"@other:test":{"display_name":"Other"}}}`)
				case strings.HasSuffix(r.URL.Path, "/gone"):
					http.NotFound(w, r)
				case strings.Contains(r.URL.Path, "/thumbnail/"):
					fmt.Fprint(w, "\x89PNG\r\n\x1a\n"+path.Base(r.URL.Path))
				default:
					t.Errorf("unexpected request %s", r.URL.Path)
					http.NotFound(w, r)
				}
			}))
			defer server.Close()
			original := httpClient
			httpClient = server.Client()
			defer func() { httpClient = original }()
			req := Request{Credentials: Credentials{Homeserver: server.URL, UserID: "@me:test", AccessToken: "test"},
				RoomID: "!room:test", EventID: "$msg", WorkspaceIcon: "mxc://test/workspace", CacheDirectory: t.TempDir()}
			d, err := Fetch(context.Background(), req)
			if err != nil || d == nil || d.Preview == nil {
				t.Fatalf("preview failed: %v", err)
			}
			if string(d.Preview.Avatar) != "\x89PNG\r\n\x1a\n"+tc.want {
				t.Errorf("unexpected avatar %q", d.Preview.Avatar)
			}
			if tc.roomName == "" && (!d.Preview.IsGroup || d.Preview.Title != "Other") {
				t.Errorf("unexpected unnamed group title %q", d.Preview.Title)
			}
		})
	}
}
