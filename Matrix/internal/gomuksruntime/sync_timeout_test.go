package gomuksruntime

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/rs/zerolog"
	"go.mau.fi/gomuks/pkg/hicli"
	"go.mau.fi/util/dbutil"
	"maunium.net/go/mautrix"
)

// A sync that times out while downloading gets twice the time on its retry,
// up to 30 minutes, since every retry downloads the whole response again.
// Other failures, including a response header timeout, leave it alone.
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
	// A real response header timeout, wrapped the way mautrix wraps it. It
	// matches context.DeadlineExceeded too, but is not a slow download.
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { <-release }))
	defer server.Close()
	defer close(release)
	_, reqErr := (&http.Client{Transport: &http.Transport{ResponseHeaderTimeout: 20 * time.Millisecond}}).Get(server.URL)
	if !errors.Is(reqErr, context.DeadlineExceeded) {
		t.Fatalf("header timeout error %v should match context.DeadlineExceeded", reqErr)
	}
	for _, failure := range []error{mautrix.HTTPError{Message: "request error", WrappedError: reqErr}, reqErr} {
		if _, err = cli.Client.Syncer.OnFailedSync(nil, failure); err != nil {
			t.Fatal(err)
		} else if got := cli.Client.Client.Timeout; got != 180*time.Second {
			t.Fatalf("header timeout %v changed the timeout to %s", failure, got)
		}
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
