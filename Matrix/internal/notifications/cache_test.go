package notifications

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/crypto/backup"
	"maunium.net/go/mautrix/crypto/goolm/session"
	"maunium.net/go/mautrix/id"
)

func TestPreviewCache(t *testing.T) {
	key, err := backup.NewMegolmBackupKey()
	if err != nil {
		t.Fatal(err)
	}
	pub := base64.RawStdEncoding.EncodeToString(key.PublicKey().Bytes())
	req := Request{
		Credentials: Credentials{UserID: "@me:test", DeviceID: "device", AccessToken: "test", BackupKey: base64.StdEncoding.EncodeToString(key.Bytes())},
		RoomID:      "!room:test", CacheDirectory: t.TempDir(),
	}
	// Two consecutive messages in one session, then a session rotation.
	events := map[string]string{}
	backups := map[string][]byte{}
	for _, ids := range [][]string{{"$one", "$two"}, {"$three"}} {
		out, err := session.NewMegolmOutboundSession()
		if err != nil {
			t.Fatal(err)
		}
		in, err := session.NewMegolmInboundSession([]byte(out.Key()))
		if err != nil {
			t.Fatal(err)
		}
		exported, err := in.Export(0)
		if err != nil {
			t.Fatal(err)
		}
		wrapped, err := backup.EncryptSessionData(key, backup.MegolmSessionData{Algorithm: id.AlgorithmMegolmV1, SenderKey: "sender", SessionKey: string(exported)})
		if err != nil {
			t.Fatal(err)
		}
		backups[string(out.ID())], err = json.Marshal(wrapped)
		if err != nil {
			t.Fatal(err)
		}
		for _, eventID := range ids {
			mention := ""
			if eventID == "$two" {
				mention = `,"m.mentions":{"user_ids":["@me:test"]}`
			}
			plain := fmt.Sprintf(`{"room_id":"!room:test","type":"m.room.message","content":{"msgtype":"m.text","body":%q%s}}`, eventID, mention)
			ciphertext, err := out.Encrypt([]byte(plain))
			if err != nil {
				t.Fatal(err)
			}
			events[eventID] = fmt.Sprintf(`{"type":"m.room.encrypted","content":{"algorithm":"m.megolm.v1.aes-sha2","sender_key":"sender","session_id":%q,"ciphertext":%q}}`, out.ID(), ciphertext)
		}
	}
	events["$clear"] = `{"type":"m.room.message","content":{"msgtype":"m.text","body":"$clear"}}`
	var calls atomic.Int32
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		path := r.URL.Path
		switch {
		case strings.HasSuffix(path, "/event/$reaction"):
			fmt.Fprint(w, `{"event_id":"$reaction","sender":"@alice:test","type":"m.reaction","content":{"m.relates_to":{"rel_type":"m.annotation","event_id":"$mine","key":"mxc://test/key"},"com.beeper.reaction.shortcode":":nice:"}}`)
		case strings.HasSuffix(path, "/event/$mine"):
			fmt.Fprintf(w, `{"event_id":"$mine","sender":"@me:test",%s`, events["$two"][1:])
		case strings.Contains(path, "/event/"):
			eventID := path[strings.LastIndex(path, "/")+1:]
			fmt.Fprintf(w, `{"event_id":%q,"sender":"@alice:test",%s`, eventID, events[eventID][1:])
		case strings.HasSuffix(path, "/room_keys/version"):
			fmt.Fprintf(w, `{"version":"1","algorithm":"m.megolm_backup.v1.curve25519-aes-sha2","auth_data":{"public_key":%q}}`, pub)
		case strings.Contains(path, "/room_keys/keys/"):
			_, sid, _ := strings.Cut(path, "/keys/!room:test/")
			fmt.Fprintf(w, `{"session_data":%s}`, backups[sid])
		case strings.Contains(path, "/state/m.room.name"):
			fmt.Fprint(w, `{"name":"Group"}`)
		case strings.Contains(path, "/state/m.room.avatar"):
			w.WriteHeader(404)
			fmt.Fprint(w, `{"errcode":"M_NOT_FOUND","error":"No avatar"}`)
		case strings.HasSuffix(path, "/state/m.room.member/@alice:test"):
			fmt.Fprint(w, `{"displayname":"Al","avatar_url":"mxc://test/reactor"}`)
		case strings.HasSuffix(path, "/thumbnail/test/reactor"):
			fmt.Fprint(w, "\x89PNG\r\n\x1a\nreactor")
		case strings.Contains(path, "/state/m.room.member"):
			fmt.Fprint(w, `{"membership":"join"}`)
		case strings.Contains(path, "/profile/"):
			fmt.Fprint(w, `{"displayname":"Alice"}`)
		case strings.HasSuffix(path, "/joined_members"):
			fmt.Fprint(w, `{"joined":{"@alice:test":{"display_name":"Alice"},"@bob:test":{"display_name":"Bob"}}}`)
		default:
			t.Errorf("unexpected request %s", path)
			w.WriteHeader(400)
		}
	}))
	defer server.Close()
	req.Homeserver = server.URL
	original := httpClient
	httpClient = server.Client()
	defer func() { httpClient = original }()

	check := func(eventID id.EventID, want int32) {
		t.Helper()
		req.EventID = eventID
		calls.Store(0)
		decision, err := Fetch(context.Background(), req)
		if err != nil {
			t.Fatal(err)
		}
		if decision.MentionsMe != (eventID == "$two") {
			t.Fatalf("unexpected mention for %s", eventID)
		}
		p := decision.Preview
		if p == nil || p.Title != "Group" || p.Body != string(eventID) || p.SenderName != "Alice" || len(p.Recipients) != 1 || p.Recipients[0].Name != "Bob" {
			t.Fatalf("bad preview %+v", p)
		}
		if n := calls.Load(); n != want {
			t.Fatalf("%s: got %d requests, want %d", eventID, n, want)
		}
	}
	check("$one", 8)
	// Another sender should reuse the list and exclude themselves.
	others := fetchRecipients(context.Background(), nil, newCache(req), req.RoomID, req.UserID, "@bob:test")
	if len(others) != 1 || others[0].Name != "Alice" {
		t.Fatalf("wrong recipients for Bob: %+v", others)
	}
	req.RoomBlocked = true
	check("$two", 1) // The mention only exists inside the encrypted event.
	req.EventID = "$one"
	if _, err := Fetch(context.Background(), req); !errors.Is(err, ErrSuppressed) {
		t.Fatalf("muted ordinary message was not suppressed: %v", err)
	}
	req.RoomBlocked = false
	check("$clear", 1)
	check("$three", 3)
	files, err := filepath.Glob(filepath.Join(newCache(req).dir, "sessions", "*"))
	if err != nil || len(files) != 1 {
		t.Fatalf("expected one session file, got %v %v", files, err)
	}
	raw, err := os.ReadFile(files[0])
	if err != nil {
		t.Fatal(err)
	}
	var stored struct {
		ID   string          `json:"session_id"`
		Data json.RawMessage `json:"session_data"`
	}
	if err = json.Unmarshal(raw, &stored); err != nil || !bytes.Equal(stored.Data, backups[stored.ID]) {
		t.Fatal("cache did not preserve the original encrypted backup")
	}
	if err = os.WriteFile(files[0], []byte("broken"), 0600); err != nil {
		t.Fatal(err)
	}
	check("$three", 3)
	check("$three", 1)
	old := time.Now().Add(-25 * time.Hour)
	if err := os.Chtimes(files[0], old, old); err != nil {
		t.Fatal(err)
	}
	check("$three", 3)
	req.DeviceID = "other"
	check("$three", 8)

	// The original contains a mention. Only the reaction's own metadata
	// should affect delivery. A warm preview still verifies ownership.
	req.EventID = "$reaction"
	for _, tc := range []struct {
		backupKey string
		body      string
		calls     int32
	}{
		{req.BackupKey, "Reacted :nice: to “$two”", 6}, // reaction, original, two backup requests, member, photo
		{req.BackupKey, "Reacted :nice: to “$two”", 2},
		{"", "Reacted :nice: to your message", 2},
	} {
		req.BackupKey = tc.backupKey
		calls.Store(0)
		d, err := Fetch(context.Background(), req)
		if err != nil || d == nil || d.Preview == nil || d.MentionsMe {
			t.Fatalf("bad reaction decision: %+v %v", d, err)
		}
		p := d.Preview
		if p.TargetEventID != "$mine" || p.Body != tc.body || p.SenderName != "Al" ||
			string(p.Avatar) != "\x89PNG\r\n\x1a\nreactor" || calls.Load() != tc.calls {
			t.Fatalf("bad reaction preview: %+v, requests: %d", p, calls.Load())
		}
	}
	req.CacheDirectory = ""
	check("$clear", 6)
}

func TestMetadataRefresh(t *testing.T) {
	c := cache{dir: t.TempDir()}
	get := func(name string, err error) string {
		return metadata(c, "names", "alice", func(out *string) error { *out = name; return err })
	}
	if get("Alice", nil) != "Alice" || get("ignored", nil) != "Alice" {
		t.Fatal("fresh cache missed")
	}
	old := time.Now().Add(-2 * metadataLifetime)
	if err := os.Chtimes(filepath.Join(c.dir, "names", hash("alice")), old, old); err != nil {
		t.Fatal(err)
	}
	if get("", errors.New("offline")) != "Alice" || get("Ali", nil) != "Ali" {
		t.Fatal("stale fallback or refresh failed")
	}
	if got := metadata(c, "names", "unknown", func(out *string) error { return mautrix.MNotFound }); got != "" {
		t.Fatal(got)
	}
}
