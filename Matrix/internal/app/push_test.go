package app

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"maunium.net/go/mautrix"

	"relay/core/internal/gomuksruntime"
)

func TestIDOnlyPusher(t *testing.T) {
	const gateway = "https://relay.test/_matrix/push/v1/notify"
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if r.Method != http.MethodPost || r.URL.Path != "/_matrix/client/v3/pushers/set" {
			t.Errorf("unexpected registration %s %s", r.Method, r.URL.Path)
		}
		var body struct {
			Kind   string
			Append bool
			Data   map[string]string
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Error(err)
		}
		if body.Kind != "http" || !body.Append || body.Data["format"] != "event_id_only" || body.Data["url"] != gateway || len(body.Data) != 2 {
			t.Errorf("unexpected pusher %+v", body)
		}
		fmt.Fprint(w, "{}")
	}))
	defer server.Close()
	ctx := context.Background()
	rt, err := gomuksruntime.New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if err = rt.Start(ctx); err != nil {
		t.Fatal(err)
	}
	defer rt.Stop()
	cli := rt.Client()
	cli.Account = &database.Account{UserID: "@me:test"}
	cli.Client, err = mautrix.NewClient(server.URL, cli.Account.UserID, "test")
	if err != nil {
		t.Fatal(err)
	}
	runtime := Runtime{rt: rt}
	_, err = runtime.updatePusher(ctx, Command{Action: "set-pusher", GatewayURL: gateway, Pushkey: strings.Repeat("a", 64), AppID: "test"})
	if err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 1 {
		t.Fatalf("expected one registration, got %d", calls.Load())
	}
}
