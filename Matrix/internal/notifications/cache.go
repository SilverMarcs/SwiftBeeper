package notifications

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"time"

	"maunium.net/go/mautrix"
)

// The extension's Caches directory is purgeable. Separate accounts and
// logins even when the same Matrix user ID appears on different servers.
type cache struct{ dir string }

func newCache(req Request) cache {
	if req.CacheDirectory == "" {
		return cache{}
	}
	scope := req.Homeserver + "\x00" + string(req.UserID) + "\x00" + string(req.DeviceID)
	return cache{dir: filepath.Join(req.CacheDirectory, "notifications", hash(scope))}
}

const metadataLifetime = time.Hour

// Cache missing state too (e.g. no room avatar). An unsuccessful refresh
// can still use the last known value without extending its lifetime.
func metadata[T any](c cache, kind, key string, fetch func(*T) error) T {
	var value T
	if data := c.read(kind, key, metadataLifetime); data != nil && json.Unmarshal(data, &value) == nil {
		return value
	}
	var fresh T
	err := fetch(&fresh)
	if err == nil || errors.Is(err, mautrix.MNotFound) {
		if data, err := json.Marshal(&fresh); err == nil {
			c.write(kind, key, data)
		}
		return fresh
	}
	var stale T
	if data := c.read(kind, key, 0); data != nil && json.Unmarshal(data, &stale) == nil {
		return stale
	}
	var zero T
	return zero
}

func (c cache) read(kind, key string, maxAge time.Duration) []byte {
	if c.dir == "" {
		return nil
	}
	path := filepath.Join(c.dir, kind, hash(key))
	if maxAge > 0 {
		info, err := os.Stat(path)
		if err != nil {
			return nil
		}
		if age := time.Since(info.ModTime()); age < 0 || age >= maxAge {
			return nil
		}
	}
	data, _ := os.ReadFile(path)
	return data
}

// write replaces the entry atomically, since pushes may resolve concurrently.
func (c cache) write(kind, key string, data []byte) {
	if c.dir == "" {
		return
	}
	dir := filepath.Join(c.dir, kind)
	if os.MkdirAll(dir, 0o700) != nil {
		return
	}
	file, err := os.CreateTemp(dir, "*.tmp")
	if err != nil {
		return
	}
	_, err = file.Write(data)
	if closeErr := file.Close(); err == nil && closeErr == nil {
		err = os.Rename(file.Name(), filepath.Join(dir, hash(key)))
	}
	if err != nil {
		_ = os.Remove(file.Name())
	}
}

func hash(value string) string {
	sum := sha256.Sum256([]byte(value))
	return hex.EncodeToString(sum[:16])
}
