package lyrics

import (
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// The standalone target is Linux. Anchor each component to an already opened
// directory; never follow a symlink or open a FIFO in blocking mode.
const maxCacheBytes = 256 << 10
const dirFlags = syscall.O_RDONLY | syscall.O_DIRECTORY | syscall.O_CLOEXEC | syscall.O_NOFOLLOW

func privateDir(path string, create bool) (*os.File, error) {
	if !filepath.IsAbs(path) {
		return nil, errors.New("invalid cache directory")
	}
	fd, e := syscall.Open("/", dirFlags, 0)
	if e != nil {
		return nil, e
	}
	for _, part := range strings.Split(strings.Trim(filepath.Clean(path), "/"), "/") {
		if part == "" {
			continue
		}
		next, err := syscall.Openat(fd, part, dirFlags, 0)
		if create && err == syscall.ENOENT {
			err = syscall.Mkdirat(fd, part, 0700)
			if err == nil || err == syscall.EEXIST {
				next, err = syscall.Openat(fd, part, dirFlags, 0)
			}
		}
		syscall.Close(fd)
		if err != nil {
			return nil, err
		}
		fd = next
	}
	return os.NewFile(uintptr(fd), path), nil
}
func readPrivate(path string, limit int64) ([]byte, error) {
	d, e := privateDir(filepath.Dir(path), false)
	if e != nil {
		return nil, e
	}
	defer d.Close()
	fd, e := syscall.Openat(int(d.Fd()), filepath.Base(path), syscall.O_RDONLY|syscall.O_CLOEXEC|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if e != nil {
		return nil, e
	}
	f := os.NewFile(uintptr(fd), "cache")
	defer f.Close()
	info, e := f.Stat()
	if e != nil || !info.Mode().IsRegular() || info.Size() > limit {
		return nil, errors.New("invalid cache entry")
	}
	data, e := io.ReadAll(io.LimitReader(f, limit+1))
	if int64(len(data)) > limit {
		return nil, errors.New("invalid cache size")
	}
	return data, e
}
func writePrivate(path string, data []byte) error {
	d, e := privateDir(filepath.Dir(path), true)
	if e != nil {
		return e
	}
	defer d.Close()
	dir := int(d.Fd())
	tmp := ".tmp-" + rand.Text()
	fd, e := syscall.Openat(dir, tmp, syscall.O_WRONLY|syscall.O_CREAT|syscall.O_EXCL|syscall.O_CLOEXEC, 0600)
	if e != nil {
		return e
	}
	f := os.NewFile(uintptr(fd), tmp)
	defer syscall.Unlinkat(dir, tmp)
	_, e = f.Write(data)
	cerr := f.Close()
	if e != nil {
		return e
	}
	if cerr != nil {
		return cerr
	}
	return syscall.Renameat(dir, tmp, dir, filepath.Base(path))
}
func removePrivate(path string) error {
	d, e := privateDir(filepath.Dir(path), false)
	if e != nil {
		return e
	}
	defer d.Close()
	return syscall.Unlinkat(int(d.Fd()), filepath.Base(path))
}

// Synchronous, streaming sweep. Only hashed entries in known shards are eligible.
// A busy cache resumes at the next shard. Expired entries are independently
// refused by loadCache even if maintenance cannot complete in this invocation.
func (c *Client) Prune() {
	if c.cacheDir == "" {
		return
	}
	marker := filepath.Join(c.cacheDir, pruneSentinel)
	start := 0
	last := int64(0)
	if data, e := readPrivate(marker, 96); e == nil {
		fields := strings.Fields(string(data))
		if len(fields) == 2 {
			last, _ = strconv.ParseInt(fields[0], 10, 64)
			start, _ = strconv.Atoi(fields[1])
			if start < 0 || start > 255 {
				start = 0
			}
			elapsed := time.Since(time.Unix(last, 0))
			if last > 0 && elapsed >= 0 && elapsed < pruneInterval {
				return
			}
		}
	}
	cutoff := time.Now().Add(-entryMaxAge)
	deadline := time.Now().Add(180 * time.Millisecond)
	for i := start; i < 256; i++ {
		shard := fmt.Sprintf("%02x", i)
		d, e := privateDir(filepath.Join(c.cacheDir, shard), false)
		if e == nil {
			for n := 0; n < 4096; n += 64 {
				names, err := d.ReadDir(64)
				for _, entry := range names {
					name := entry.Name()
					if len(name) != 69 || !strings.HasPrefix(name, shard) || !strings.HasSuffix(name, ".json") || strings.Trim(name[:64], "0123456789abcdef") != "" || !entry.Type().IsRegular() {
						continue
					}
					info, e := entry.Info()
					if e == nil && info.Mode().IsRegular() && info.ModTime().Before(cutoff) {
						_ = syscall.Unlinkat(int(d.Fd()), name)
					}
				}
				if err != nil || time.Now().After(deadline) {
					break
				}
			}
			d.Close()
		}
		if i < 255 && time.Now().After(deadline) {
			_ = writePrivate(marker, []byte(fmt.Sprintf("0 %d", i+1)))
			return
		}
	}
	_ = writePrivate(marker, []byte(fmt.Sprintf("%d 0", time.Now().Unix())))
}
