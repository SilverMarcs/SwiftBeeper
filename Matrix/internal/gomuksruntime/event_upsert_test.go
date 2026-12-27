package gomuksruntime

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"runtime"
	"testing"
	"time"
	"weak"

	"github.com/rs/zerolog"
	"go.mau.fi/gomuks/pkg/hicli/database"
	"go.mau.fi/util/dbutil"
	"go.mau.fi/util/jsontime"
	"maunium.net/go/mautrix/id"
)

const upsertTestRoom = id.RoomID("!room:example.com")

// openUpsertTestDB opens the profile database the way Start does.
func openUpsertTestDB(t *testing.T, dir string) *database.Database {
	t.Helper()
	rawDB, err := dbutil.NewFromConfig("gomuks", dbutil.Config{PoolConfig: dbutil.PoolConfig{
		Type: "sqlite3-fk-wal", URI: fmt.Sprintf("file:%s/gomuks.db?_txlock=immediate", dir),
		MaxOpenConns: 5, MaxIdleConns: 1,
	}}, dbutil.ZeroLogger(zerolog.Nop()))
	if err != nil {
		t.Fatal(err)
	}
	rawDB.Owner, rawDB.IgnoreForeignTables = "hicli", true
	db := database.New(rawDB)
	if err = db.Upgrade(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err = db.Room.CreateRow(context.Background(), upsertTestRoom); err != nil {
		t.Fatal(err)
	}
	return db
}

func upsertTestEvent(eventID string) *database.Event {
	return &database.Event{
		RoomID:    upsertTestRoom,
		ID:        id.EventID(eventID),
		Sender:    "@alice:example.com",
		Type:      "m.room.message",
		Timestamp: jsontime.UM(time.UnixMilli(1700000000000)),
		Content:   json.RawMessage(`{"msgtype":"m.text","body":"` + eventID + `"}`),
		Unsigned:  json.RawMessage(`{}`),
	}
}

// upsertInTxn saves events the way sync does: in one transaction.
func upsertInTxn(t *testing.T, db *database.Database, eventIDs ...string) []database.EventRowID {
	t.Helper()
	rowIDs := make([]database.EventRowID, len(eventIDs))
	err := db.DoTxn(context.Background(), nil, func(ctx context.Context) error {
		for i, eventID := range eventIDs {
			var err error
			if rowIDs[i], err = db.Event.Upsert(ctx, upsertTestEvent(eventID)); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return rowIDs
}

func requireStored(t *testing.T, db *database.Database, eventID string, rowID database.EventRowID) {
	t.Helper()
	evt, err := db.Event.GetByID(context.Background(), id.EventID(eventID))
	if err != nil {
		t.Fatal(err)
	} else if evt == nil || evt.RowID != rowID || string(evt.Content) != string(upsertTestEvent(eventID).Content) {
		t.Fatalf("%s: got %+v, want row %d", eventID, evt, rowID)
	}
}

// The event upsert reuses one prepared statement per transaction. It must
// keep working across transactions, rollbacks, schema changes and reopening
// the store, which the share extension and background suspension do.
func TestEventUpsertAcrossTransactions(t *testing.T) {
	dir := t.TempDir()
	db := openUpsertTestDB(t, dir)
	ctx := context.Background()

	first := upsertInTxn(t, db, "$a", "$b", "$c")
	if first[0] == 0 || first[0] == first[1] || first[1] == first[2] {
		t.Fatalf("unexpected row IDs %v", first)
	}
	// A conflicting upsert in a later transaction returns the existing row.
	again := upsertInTxn(t, db, "$b", "$d")
	if again[0] != first[1] {
		t.Fatalf("upsert of existing event returned row %d, want %d", again[0], first[1])
	}

	// A rolled back transaction stores nothing and leaves the next one working.
	rollback := errors.New("rollback")
	err := db.DoTxn(ctx, nil, func(ctx context.Context) error {
		if _, err := db.Event.Upsert(ctx, upsertTestEvent("$rolled-back")); err != nil {
			return err
		}
		return rollback
	})
	if !errors.Is(err, rollback) {
		t.Fatal(err)
	}
	if evt, err := db.Event.GetByID(ctx, "$rolled-back"); err != nil || evt != nil {
		t.Fatalf("rolled back event stored: %v %v", evt, err)
	}

	// A migration after the statement was prepared.
	if _, err = db.Exec(ctx, `ALTER TABLE event ADD COLUMN upsert_test TEXT`); err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(ctx, `DROP INDEX event_mention_idx`); err != nil {
		t.Fatal(err)
	}
	afterMigration := upsertInTxn(t, db, "$e")

	// Outside a transaction it runs the plain query.
	outside, err := db.Event.Upsert(ctx, upsertTestEvent("$f"))
	if err != nil {
		t.Fatal(err)
	}

	// Closing and reopening the store, as the share extension does.
	db.Close()
	db = openUpsertTestDB(t, dir)
	defer db.Close()
	reopened := upsertInTxn(t, db, "$g", "$a")
	if reopened[1] != first[0] {
		t.Fatalf("upsert after reopen returned row %d, want %d", reopened[1], first[0])
	}

	for eventID, rowID := range map[string]database.EventRowID{
		"$a": first[0], "$b": first[1], "$c": first[2], "$d": again[1],
		"$e": afterMigration[0], "$f": outside, "$g": reopened[0],
	} {
		requireStored(t, db, eventID, rowID)
	}
	var count int
	if err = db.QueryRow(ctx, `SELECT COUNT(*) FROM event`).Scan(&count); err != nil || count != 7 {
		t.Fatalf("got %d events (%v), want 7", count, err)
	}
}

type upsertPayloadKey struct{}

// The statement is kept between calls, but must not keep a finished
// transaction alive: its context holds the whole sync payload.
func TestEventUpsertRetainsNoTransaction(t *testing.T) {
	db := openUpsertTestDB(t, t.TempDir())
	defer db.Close()
	rollback := errors.New("rollback")
	for _, txnErr := range []error{nil, rollback} {
		var payload weak.Pointer[[]byte]
		var underlying weak.Pointer[sql.Tx]
		func() {
			data := make([]byte, 1<<20)
			payload = weak.Make(&data)
			ctx := context.WithValue(context.Background(), upsertPayloadKey{}, &data)
			err := db.DoTxn(ctx, nil, func(ctx context.Context) error {
				underlying = weak.Make(db.Execable(ctx).(*dbutil.LoggingTxn).UnderlyingTx)
				if _, err := db.Event.Upsert(ctx, upsertTestEvent(fmt.Sprintf("$retained-%v", txnErr))); err != nil {
					return err
				}
				return txnErr
			})
			if !errors.Is(err, txnErr) {
				t.Fatal(err)
			}
		}()
		for i := 0; i < 5 && (payload.Value() != nil || underlying.Value() != nil); i++ {
			runtime.GC()
		}
		if payload.Value() != nil || underlying.Value() != nil {
			t.Fatalf("transaction ending with %v is still retained", txnErr)
		}
	}
}
