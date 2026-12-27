// Package gomuksruntime owns the on-device gomuks client and its SQLite store.
package gomuksruntime

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"sync/atomic"
	"time"

	"github.com/rs/zerolog"
	"go.mau.fi/gomuks/pkg/hicli"
	"go.mau.fi/util/dbutil"
	"golang.org/x/net/http2"
	"maunium.net/go/mautrix"
)

// Runtime owns the on-device Matrix client and its SQLite store.
// The upstream gomuks web application and server are not part of Relay.
type Runtime struct {
	dataDir string
	client  atomic.Pointer[hicli.HiClient]
	onEvent func(any)
}

func New(stateDir string) (*Runtime, error) {
	if stateDir == "" {
		return nil, errors.New("Matrix profile directory is required")
	}
	root, err := filepath.Abs(stateDir)
	if err != nil {
		return nil, err
	}
	// Preserve the existing profile layout and encryption pickle key.
	return &Runtime{dataDir: filepath.Join(root, "data")}, nil
}

// Start opens the database and resumes the stored session, if any. It does
// nothing when the client is already running.
func (r *Runtime) Start(ctx context.Context) error {
	if r.client.Load() != nil {
		return nil
	}
	if err := os.MkdirAll(r.dataDir, 0o700); err != nil {
		return err
	}
	log := zerolog.Nop()
	// Keep every connection once opened. A connection closed after a burst of
	// parallel commands, such as a chat opening while avatars load, costs a
	// reopen, a schema parse and a cold page cache on the next burst. Idle
	// connections hold no locks, and Stop closes them all.
	rawDB, err := dbutil.NewFromConfig("gomuks", dbutil.Config{PoolConfig: dbutil.PoolConfig{
		Type:         "sqlite3-fk-wal",
		URI:          fmt.Sprintf("file:%s/gomuks.db?_txlock=immediate", r.dataDir),
		MaxOpenConns: 5, MaxIdleConns: 5,
	}}, dbutil.ZeroLogger(log))
	if err != nil {
		return fmt.Errorf("failed to open database: %w", err)
	}
	hicli.InitialDeviceDisplayName = "Relay"
	cli := hicli.New(rawDB, nil, log, []byte("meow"), r.emit)
	if transport, ok := cli.Client.Client.Transport.(*http.Transport); ok {
		transport.ForceAttemptHTTP2 = false
		h2, err := http2.ConfigureTransports(transport)
		if err != nil {
			cli.Stop()
			return err
		}
		h2.ReadIdleTimeout = 30 * time.Second
	}
	userID, err := cli.DB.Account.GetFirstUserID(ctx)
	if err == nil {
		err = cli.StartLocal(ctx, userID)
	}
	if err != nil {
		cli.Stop()
		return fmt.Errorf("failed to start Matrix client: %w", err)
	}
	r.client.Store(cli)
	return nil
}

func (r *Runtime) Stop() {
	if cli := r.client.Swap(nil); cli != nil {
		cli.Stop()
	}
}

func (r *Runtime) Client() *hicli.HiClient { return r.client.Load() }

// SetEventHandler routes sync events straight to their one in-process
// consumer. Set it before Start.
func (r *Runtime) SetEventHandler(handler func(any)) {
	r.onEvent = handler
}

func (r *Runtime) emit(evt any) {
	if r.onEvent != nil {
		r.onEvent(evt)
	}
}

// Logout ends the server session, deletes the local profile and starts a
// fresh client with no account.
func (r *Runtime) Logout(ctx context.Context) error {
	cli := r.client.Load()
	if cli == nil {
		return errors.New("Matrix client is not running")
	}
	_, err := cli.Client.Logout(ctx)
	if err != nil && !errors.Is(err, mautrix.MUnknownToken) {
		return err
	}
	r.Stop()
	if err = os.RemoveAll(r.dataDir); err != nil {
		return err
	}
	// Older builds created an upstream cache directory beside the database.
	if err = os.RemoveAll(filepath.Join(filepath.Dir(r.dataDir), "cache")); err != nil {
		return err
	}
	return r.Start(context.Background())
}

// DataDir is the profile directory holding the database and media caches.
func (r *Runtime) DataDir() string {
	return r.dataDir
}
