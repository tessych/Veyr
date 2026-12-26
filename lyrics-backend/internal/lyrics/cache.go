package lyrics

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const (
	cacheVersion  = 7
	negativeTTL   = 14 * 24 * time.Hour
	upgradeTTL    = 14 * 24 * time.Hour
	entryMaxAge   = 90 * 24 * time.Hour
	pruneInterval = 24 * time.Hour
	pruneSentinel = ".lastprune"
)

type cacheEntry struct {
	Version int      `json:"v"`
	Fetched int64    `json:"fetched"`
	Source  Provider `json:"source,omitempty"`
	Miss    bool     `json:"miss,omitempty"`
	Lyrics
}

func (e *cacheEntry) awaitsWordSync() bool {
	return len(e.Synced) > 0 && !e.wordSynced() && time.Since(time.Unix(e.Fetched, 0)) > upgradeTTL
}

func trackIdentity(req Request) string {
	return fold(req.Artist) + "\n" + fold(req.Title) + "\n" + fold(req.Album) + "\n" + strconv.Itoa(req.seconds())
}

func cacheKey(req Request) string {
	sum := sha256.Sum256([]byte("lyrics/v" + strconv.Itoa(cacheVersion) + "\n" + trackIdentity(req)))
	return hex.EncodeToString(sum[:])
}

func providerCacheKey(provider Provider, req Request) string {
	key := cacheKey(req)
	if provider == LRCLIB {
		return key
	}
	sum := sha256.Sum256([]byte(string(provider) + "\n" + key))
	return hex.EncodeToString(sum[:])
}

func fold(s string) string {
	return strings.Join(strings.Fields(strings.ToLower(s)), " ")
}

func (c *Client) cachePath(key string) string {
	return filepath.Join(c.cacheDir, key[:2], key+".json")
}

func (c *Client) loadCache(key string) (*cacheEntry, bool) {
	if c.cacheDir == "" {
		return nil, false
	}
	data, err := readPrivate(c.cachePath(key), maxCacheBytes)
	if err != nil {
		return nil, false
	}

	var entry cacheEntry
	if err := json.Unmarshal(data, &entry); err != nil || entry.Version != cacheVersion || time.Since(time.Unix(entry.Fetched, 0)) > entryMaxAge {
		return nil, false
	}
	if entry.Miss && time.Since(time.Unix(entry.Fetched, 0)) > negativeTTL {
		return nil, false
	}
	return &entry, true
}

func (c *Client) storeCache(key string, entry *cacheEntry) {
	if c.cacheDir == "" {
		return
	}
	entry.Version = cacheVersion
	entry.Fetched = time.Now().Unix()

	data, err := json.Marshal(entry)
	if err != nil {
		return
	}

	if len(data) <= maxCacheBytes {
		_ = writePrivate(c.cachePath(key), data)
	}
}
