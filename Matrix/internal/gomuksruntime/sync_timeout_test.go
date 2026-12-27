package gomuksruntime

import (
	"context"
	"errors"
	"fmt"
	"io"
	"testing"
	"time"

	"github.com/rs/zerolog"
	"go.mau.fi/gomuks/pkg/hicli"
	"go.mau.fi/util/dbutil"
	"maunium.net/go/mautrix"
)

// A sync that times out while downloading gets twice the time on its retry,
// up to 30 minutes, since every retry downloads the whole response again.
// Other failures leave the timeout alone.
func TestSyncTimeoutGrowsAfterTimeouts(t *testing.T) {
	rawDB, err := dbutil.NewFromConfig("gomuks", dbutil.Config{PoolConfig: dbutil.PoolConfig{
		Type: "sqlite3-fk-wal", URI: fmt.Sprintf("file:%s/gomuks.db?_txlock=immediate", t.TempDir()),
		MaxOpenConns: 1, MaxIdleConns: 1,
	}}, dbutil.ZeroLogger(zerolog.Nop()))
	if err != nil {
		t.Fatal(err)
	}
	cli := hicli.New(rawDB, nil, zerolog.Nop(), []byte("test"), func(any) {})
	defer rawDB.Close()
	cli.Client.Client.Timeout = 180 * time.Second
	bodyTimeout := mautrix.HTTPError{Message: "failed to read response body", WrappedError: fmt.Errorf("read: %w", context.DeadlineExceeded)}

	if _, err = cli.Client.Syncer.OnFailedSync(nil, mautrix.HTTPError{Message: "failed to read response body", WrappedError: io.ErrUnexpectedEOF}); err != nil {
		t.Fatal(err)
	} else if got := cli.Client.Client.Timeout; got != 180*time.Second {
		t.Fatalf("dropped connection changed the timeout to %s", got)
	}
	for _, want := range []time.Duration{360 * time.Second, 720 * time.Second, 1440 * time.Second, 30 * time.Minute, 30 * time.Minute} {
		if _, err = cli.Client.Syncer.OnFailedSync(nil, bodyTimeout); err != nil {
			t.Fatal(err)
		} else if got := cli.Client.Client.Timeout; got != want {
			t.Fatalf("timeout after a timed out sync is %s, want %s", got, want)
		}
	}
	if !errors.Is(bodyTimeout, context.DeadlineExceeded) {
		t.Fatal("test error should match a client timeout")
	}
}
