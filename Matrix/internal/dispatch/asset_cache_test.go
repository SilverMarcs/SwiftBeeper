package dispatch

import (
	"context"
	"errors"
	"io"
	"testing"
	"time"
)

// A download slower than one command's deadline reports that it's still
// running, and the next request gets its result without starting another.
func TestSlowDownloadIsJoined(t *testing.T) {
	cache := newAssetCache()
	release := make(chan struct{})
	fetches := 0
	fetch := func(context.Context) error {
		fetches++
		<-release
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Millisecond)
	defer cancel()
	if _, err := cache.download(ctx, "media", fetch); !errors.Is(err, ErrAssetDownloading) {
		t.Fatalf("got %v, want ErrAssetDownloading", err)
	}
	time.AfterFunc(10*time.Millisecond, func() { close(release) })
	path, err := cache.download(context.Background(), "media", fetch)
	if err != nil || path != "media" {
		t.Fatalf("got %q, %v", path, err)
	}
	if fetches != 1 {
		t.Fatalf("started %d downloads, want 1", fetches)
	}
}

func TestStallGuard(t *testing.T) {
	const timeout = 200 * time.Millisecond
	ctx, guard := newStallGuard(context.Background(), timeout)
	defer guard.stop()
	input, output := io.Pipe()
	body := guard.watch(input)
	// Bytes keep arriving for longer than the timeout.
	for range 6 {
		go output.Write([]byte{1})
		if _, err := body.Read(make([]byte, 1)); err != nil {
			t.Fatal(err)
		}
		time.Sleep(timeout / 4)
	}
	if ctx.Err() != nil {
		t.Fatal("cancelled a download that was making progress")
	}
	select {
	case <-ctx.Done():
	case <-time.After(10 * timeout):
		t.Fatal("didn't cancel a stalled download")
	}
}
