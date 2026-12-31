package dispatch

import (
	"context"
	"fmt"
	"testing"

	"go.mau.fi/gomuks/pkg/hicli/database"
	"maunium.net/go/mautrix/id"

	"relay/core/internal/gomuksruntime"
)

func TestNotificationArtwork(t *testing.T) {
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
	empty, direct := "", "@contact:test"
	cases := []struct {
		protocol, name, icon string
		dmUser               *string
		want                 notificationArtwork
	}{
		{"discordgo", "Orbit Club", "mxc://test/server", nil, notificationArtwork{Icon: "mxc://test/server", DiscordServer: "Orbit Club"}},
		{"discord", "orbit-club", "", &empty, notificationArtwork{DiscordServer: "orbit-club"}},
		{"discordgo", " ", "", nil, notificationArtwork{Icon: "mxc://test/logo"}},
		{"discordgo", "", "", &direct, notificationArtwork{}},
		{"slackgo", "Orbit", "mxc://test/workspace", nil, notificationArtwork{Icon: "mxc://test/workspace", SlackWorkspace: "Orbit"}},
		{"slack", " Orbit ", "", nil, notificationArtwork{SlackWorkspace: "Orbit"}},
		{"slack", "Orbit", "mxc://test/workspace", &direct, notificationArtwork{}},
		{"whatsapp", "Orbit", "mxc://test/community", nil, notificationArtwork{}},
	}
	for i, tc := range cases {
		room := fmt.Sprintf("!room%d:test", i)
		content := fmt.Sprintf(`{"protocol":{"id":%q,"avatar_url":"mxc://test/logo"},"network":{"displayname":%q,"avatar_url":%q}}`, tc.protocol, tc.name, tc.icon)
		if _, err = cli.DB.Exec(ctx, `INSERT INTO room (room_id,dm_user_id) VALUES (?,?)`, room, tc.dmUser); err != nil {
			t.Fatal(err)
		}
		if _, err = cli.DB.Exec(ctx, `INSERT INTO event (room_id,event_id,sender,type,state_key,timestamp,content,unsigned)
			VALUES (?,?,'@bot:test','m.bridge','',0,?,'{}')`, room, fmt.Sprintf("$event%d", i), content); err != nil {
			t.Fatal(err)
		}
	}
	if _, err = cli.DB.Exec(ctx, `INSERT INTO current_state (room_id,event_type,state_key,event_rowid)
		SELECT room_id,type,state_key,rowid FROM event WHERE type='m.bridge'`); err != nil {
		t.Fatal(err)
	}
	got, err := (&Dispatcher{rt: rt}).notificationArtwork(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for i, tc := range cases {
		room := id.RoomID(fmt.Sprintf("!room%d:test", i))
		if got[room] != tc.want {
			t.Errorf("%s: got %+v, want %+v", room, got[room], tc.want)
		}
	}
}
