package lyrics

import (
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestStandalonePrivateCache(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "ab", "entry")
	if e := writePrivate(p, []byte("ok")); e != nil {
		t.Fatal(e)
	}
	b, e := readPrivate(p, 2)
	if e != nil || string(b) != "ok" {
		t.Fatal(e)
	}
	if _, e = readPrivate(p, 1); e == nil {
		t.Fatal("oversize accepted")
	}
	ref := filepath.Join(dir, "ref")
	if e = os.Symlink(p, ref); e != nil {
		t.Fatal(e)
	}
	if _, e = readPrivate(ref, 32); e == nil {
		t.Fatal("symlink accepted")
	}
	if e = os.Symlink(filepath.Dir(p), filepath.Join(dir, "alias")); e != nil {
		t.Fatal(e)
	}
	if _, e = readPrivate(filepath.Join(dir, "alias", "entry"), 32); e == nil {
		t.Fatal("parent symlink accepted")
	}
	if e = syscall.Mkfifo(filepath.Join(dir, "pipe"), 0600); e != nil {
		t.Fatal(e)
	}
	if _, e = readPrivate(filepath.Join(dir, "pipe"), 32); e == nil {
		t.Fatal("fifo accepted")
	}
}
func TestStandaloneSyncPrune(t *testing.T) {
	dir := t.TempDir()
	c := New(Options{CacheDir: dir})
	name := filepath.Join(dir, "00", strings.Repeat("0", 64)+".json")
	if e := writePrivate(name, []byte("{}")); e != nil {
		t.Fatal(e)
	}
	old := time.Now().Add(-91 * 24 * time.Hour)
	if e := os.Chtimes(name, old, old); e != nil {
		t.Fatal(e)
	}
	c.Prune()
	if _, e := os.Lstat(name); !os.IsNotExist(e) {
		t.Fatalf("not pruned: %v", e)
	}
}
