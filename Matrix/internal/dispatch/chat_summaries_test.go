package dispatch

import (
	"context"
	"fmt"
	"slices"
	"testing"

	"relay/core/internal/gomuksruntime"
)

// TestLoadRoomPageWalksTies pages through rooms that share timestamps across
// page boundaries and expects each room exactly once, in sidebar order.
func TestLoadRoomPageWalksTies(t *testing.T) {
	ctx := context.Background()
	rt, err := gomuksruntime.New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if err = rt.Start(ctx); err != nil {
		t.Fatal(err)
	}
	defer rt.Stop()
	db := rt.Client().DB
	var want []string
	for i := range 3 * roomPageSize {
		roomID := fmt.Sprintf("!r%03d:example.org", i)
		// Seven rooms per timestamp, so ties straddle every page boundary.
		ts := 1000 - i/7
		if _, err = db.Exec(ctx, `INSERT INTO room (room_id, room_type, sorting_timestamp) VALUES (?, '', ?)`, roomID, ts); err != nil {
			t.Fatal(err)
		}
		want = append(want, roomID)
	}
	for _, roomID := range []string{"!space:example.org", string(bookmarksRoomID), "!quiet:example.org"} {
		roomType, ts := "", 0
		if roomID == "!space:example.org" {
			roomType, ts = "m.space", 2000
		} else if roomID == string(bookmarksRoomID) {
			ts = 1000
		}
		if _, err = db.Exec(ctx, `INSERT INTO room (room_id, room_type, sorting_timestamp) VALUES (?, ?, ?)`, roomID, roomType, ts); err != nil {
			t.Fatal(err)
		}
	}

	var got []string
	var position *roomPosition
	for {
		rooms, err := (&Dispatcher{rt: rt}).loadRoomPage(ctx, position)
		if err != nil {
			t.Fatal(err)
		}
		for _, room := range rooms {
			got = append(got, string(room.ID))
		}
		if len(rooms) < roomPageSize {
			break
		}
		last := rooms[len(rooms)-1]
		position = &roomPosition{ts: last.SortingTimestamp.UnixMilli(), roomID: string(last.ID)}
	}
	if !slices.Equal(got, want) {
		t.Fatalf("walk returned %d rooms, want %d:\n got %v\nwant %v", len(got), len(want), got, want)
	}
}
