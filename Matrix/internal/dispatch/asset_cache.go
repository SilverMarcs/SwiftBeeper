package dispatch

import (
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const (
	// The downloaded-media cache is kept under this size, dropping the files
	// used longest ago. It lives in the app group, which iOS never purges.
	maxAssetCacheBytes = int64(500 * 1024 * 1024)
	// Pruning trims to this share of the cap, so it doesn't run per download.
	assetCachePruneTarget = maxAssetCacheBytes * 8 / 10
	// How long one download may take, independent of any one caller.
	assetDownloadTimeout = 10 * time.Minute
	// A download that receives nothing for this long has lost its connection.
	assetStallTimeout = 30 * time.Second
	// Staged uploads that were never sent are dropped after this long.
	staleUploadAge = 24 * time.Hour
)

// ErrAssetDownloading means the caller's time ran out while the download is
// still making progress. Asking for the same media again joins it.
var ErrAssetDownloading = errors.New("media is still downloading")

// assetCache shares downloads of the same media between concurrent callers
// and keeps the cache directory bounded.
type assetCache struct {
	mu      sync.Mutex
	flights map[string]*assetFlight
	pruning atomic.Bool
}

type assetFlight struct {
	done chan struct{}
	err  error
}

func newAssetCache() *assetCache {
	return &assetCache{flights: make(map[string]*assetFlight)}
}

// download runs fetch once per path at a time. Every caller waits for the
// same result, or for its own context. The download keeps its own deadline:
// a command gives up after the FFI's 20 seconds, which must stay short so the
// iOS app can close the store before it's suspended, but a slow download
// carries on and the next request for the same media joins it instead of
// starting over. ErrAssetDownloading tells the caller to make that request.
func (c *assetCache) download(ctx context.Context, path string, fetch func(context.Context) error) (string, error) {
	c.mu.Lock()
	flight, running := c.flights[path]
	if !running {
		flight = &assetFlight{done: make(chan struct{})}
		c.flights[path] = flight
		go func() {
			fetchCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), assetDownloadTimeout)
			defer cancel()
			flight.err = fetch(fetchCtx)
			c.mu.Lock()
			delete(c.flights, path)
			c.mu.Unlock()
			close(flight.done)
		}()
	}
	c.mu.Unlock()

	select {
	case <-flight.done:
		if flight.err != nil {
			return "", flight.err
		}
		return path, nil
	case <-ctx.Done():
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			return "", ErrAssetDownloading
		}
		return "", ctx.Err()
	}
}

// stallGuard cancels a download once nothing has arrived for its timeout.
type stallGuard struct {
	timer   *time.Timer
	timeout time.Duration
}

func newStallGuard(ctx context.Context, timeout time.Duration) (context.Context, *stallGuard) {
	ctx, cancel := context.WithCancel(ctx)
	return ctx, &stallGuard{time.AfterFunc(timeout, cancel), timeout}
}

func (g *stallGuard) stop() { g.timer.Stop() }

// watch returns body, restarting the timeout whenever bytes arrive.
func (g *stallGuard) watch(body io.Reader) io.Reader { return stallGuardedReader{body, g} }

type stallGuardedReader struct {
	io.Reader
	guard *stallGuard
}

func (r stallGuardedReader) Read(p []byte) (int, error) {
	n, err := r.Reader.Read(p)
	if n > 0 {
		r.guard.timer.Reset(r.guard.timeout)
	}
	return n, err
}

// touch marks a cached file as just used, for least-recently-used pruning.
func (c *assetCache) touch(path string) {
	now := time.Now()
	_ = os.Chtimes(path, now, now)
}

// pruneSoon trims the cache in the background, once at a time.
func (c *assetCache) pruneSoon(cacheDir, uploadDir string) {
	if !c.pruning.CompareAndSwap(false, true) {
		return
	}
	go func() {
		defer c.pruning.Store(false)
		pruneAssetCache(cacheDir)
		removeStaleUploads(uploadDir, staleUploadAge)
	}()
}

// pruneAssetCache deletes the least recently used files once the cache is
// over its cap, down to the prune target. Downloads in progress are skipped.
func pruneAssetCache(cacheDir string) {
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		return
	}
	type cachedFile struct {
		path     string
		size     int64
		lastUsed time.Time
	}
	files := make([]cachedFile, 0, len(entries))
	var total int64
	for _, entry := range entries {
		if entry.IsDir() || strings.HasPrefix(entry.Name(), "download-") {
			continue
		}
		info, err := entry.Info()
		if err != nil {
			continue
		}
		files = append(files, cachedFile{filepath.Join(cacheDir, entry.Name()), info.Size(), info.ModTime()})
		total += info.Size()
	}
	if total <= maxAssetCacheBytes {
		return
	}
	sort.Slice(files, func(i, j int) bool { return files[i].lastUsed.Before(files[j].lastUsed) })
	for _, file := range files {
		if total <= assetCachePruneTarget {
			return
		}
		if os.Remove(file.path) == nil {
			total -= file.size
		}
	}
}

// removeStaleUploads deletes staged uploads older than maxAge, which a send
// never picked up.
func removeStaleUploads(uploadDir string, maxAge time.Duration) {
	entries, err := os.ReadDir(uploadDir)
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-maxAge)
	for _, entry := range entries {
		info, err := entry.Info()
		if err != nil || info.ModTime().After(cutoff) {
			continue
		}
		_ = os.RemoveAll(filepath.Join(uploadDir, entry.Name()))
	}
}
