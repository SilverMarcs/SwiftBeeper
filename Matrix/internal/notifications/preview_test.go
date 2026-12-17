package notifications

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"maunium.net/go/mautrix"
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
		_, _, err := notificationBody(context.Background(), nil, req, "@other:test", tc.typ, []byte(tc.content))
		if (err != nil && !errors.Is(err, ErrSuppressed)) || errors.Is(err, ErrSuppressed) != tc.suppress ||
			mentionsUser([]byte(tc.content), req.UserID) != tc.mention {
			t.Errorf("unexpected decision for %s %s: %v", tc.typ, tc.content, err)
		}
	}
}

func TestReactionNotification(t *testing.T) {
	req := Request{Credentials: Credentials{UserID: "@me:test"}, RoomID: "!room:test"}
	for _, author := range []string{"@me:test", "@someone:test", ""} {
		t.Run(author, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if author == "" {
					http.Error(w, "offline", http.StatusBadGateway)
					return
				}
				fmt.Fprintf(w, `{"type":"m.room.message","sender":%q,"event_id":"$original","content":{}}`, author)
			}))
			defer server.Close()
			cli, err := mautrix.NewClient(server.URL, req.UserID, "test")
			if err != nil {
				t.Fatal(err)
			}
			body := []byte(`{"m.relates_to":{"rel_type":"m.annotation","event_id":"$original","key":"👍"}}`)
			_, target, err := notificationBody(context.Background(), cli, req, "@other:test", "m.reaction", body)
			switch author {
			case "@me:test":
				if err != nil || target != "$original" {
					t.Fatalf("expected reaction preview, got %s %v", target, err)
				}
			case "@someone:test":
				if !errors.Is(err, ErrSuppressed) {
					t.Fatalf("expected suppression, got %v", err)
				}
			default:
				if err == nil || errors.Is(err, ErrSuppressed) {
					t.Fatalf("expected fallback, got %v", err)
				}
			}
		})
	}
}
