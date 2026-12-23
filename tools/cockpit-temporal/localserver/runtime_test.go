package localserver

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

func runtimeDir(t *testing.T, parent, name string, age time.Duration) string {
	t.Helper()
	dir := filepath.Join(parent, name)
	if err := os.MkdirAll(filepath.Join(dir, "embedded-postgres-1"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "ca.pem"), []byte("pem"), 0600); err != nil {
		t.Fatal(err)
	}
	when := time.Now().Add(-age)
	if err := os.Chtimes(dir, when, when); err != nil {
		t.Fatal(err)
	}
	return dir
}

func exists(path string) bool { _, err := os.Lstat(path); return err == nil }

// lockedRuntimeDir is a runtime directory whose server holds the lock until the test ends.
func lockedRuntimeDir(t *testing.T, parent, name string, age time.Duration) string {
	t.Helper()
	dir := runtimeDir(t, parent, name, age)
	lock, err := LockRuntime(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { UnlockRuntime(lock) })
	return dir
}

func assertKept(t *testing.T, paths ...string) {
	t.Helper()
	for _, kept := range paths {
		if !exists(kept) {
			t.Fatalf("%s was removed", kept)
		}
	}
}

// A later launch removes the directories of servers that are gone and keeps every directory a server still uses.
func TestSweepRemovesOnlyAbandonedRuntimeDirectories(t *testing.T) {
	parent := t.TempDir()
	self := lockedRuntimeDir(t, parent, "mvt-self", 48*time.Hour)

	live := lockedRuntimeDir(t, parent, "mvt-live", 72*time.Hour)
	_ = os.Chtimes(live, time.Now().Add(-72*time.Hour), time.Now().Add(-72*time.Hour))

	// A server that ended without unlocking: its lock file stays, nobody holds the lock.
	dead := runtimeDir(t, parent, "mvt-dead", 72*time.Hour)
	if err := os.WriteFile(filepath.Join(dead, runtimeLockName), nil, 0600); err != nil {
		t.Fatal(err)
	}
	_ = os.Chtimes(dead, time.Now().Add(-72*time.Hour), time.Now().Add(-72*time.Hour))
	// A server killed before it took its lock.
	unlocked := runtimeDir(t, parent, "mvt-unlocked", time.Hour)
	// A server that is starting and has not taken its lock yet.
	starting := runtimeDir(t, parent, "mvt-starting", time.Minute)
	// Not the app's: other names and a link to a runtime-looking directory elsewhere stay.
	other := runtimeDir(t, parent, "postgres-data", 72*time.Hour)
	outside := runtimeDir(t, t.TempDir(), "mvt-outside", 72*time.Hour)
	link := filepath.Join(parent, "mvt-link")
	if err := os.Symlink(outside, link); err != nil {
		t.Fatal(err)
	}

	removed := SweepStaleRuntimes(self, time.Now())

	if len(removed) != 2 || exists(dead) || exists(unlocked) {
		t.Fatalf("abandoned directories were not removed: removed %v", removed)
	}
	assertKept(t, self, live, starting, other, outside, link)
	if !exists(filepath.Join(live, "ca.pem")) || !exists(filepath.Join(self, "ca.pem")) {
		t.Fatal("a running server lost its TLS identity")
	}
}

// The lock belongs to the server process: a second server cannot take a directory in use, and the lock ends with the
// process even when it is killed, which is what lets a later sweep remove the directory.
func TestRuntimeLockEndsWithAKilledServer(t *testing.T) {
	dir := runtimeDir(t, t.TempDir(), "mvt-killed", 0)
	child := exec.Command(os.Args[0], "-test.run=^TestHoldRuntimeLockHelper$")
	child.Env = append(os.Environ(), "MARKVIEW_RUNTIME_LOCK_DIR="+dir)
	if err := child.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = child.Process.Kill(); _ = child.Wait() }()
	deadline := time.Now().Add(10 * time.Second)
	for {
		second, err := LockRuntime(dir)
		if err != nil {
			break // the child holds it
		}
		_ = second.Close()
		if time.Now().After(deadline) {
			t.Fatal("the server process never took its lock")
		}
		time.Sleep(20 * time.Millisecond)
	}
	old := time.Now().Add(-time.Hour)
	_ = os.Chtimes(dir, old, old)
	if abandoned(dir, time.Now()) {
		t.Fatal("the directory of a running server looks abandoned")
	}
	if err := child.Process.Kill(); err != nil { // SIGKILL: no cleanup runs
		t.Fatal(err)
	}
	_ = child.Wait()
	if !exists(filepath.Join(dir, runtimeLockName)) || !abandoned(dir, time.Now()) {
		t.Fatal("the directory of a killed server still looks in use")
	}
}

// TestHoldRuntimeLockHelper is the server process of TestRuntimeLockEndsWithAKilledServer.
func TestHoldRuntimeLockHelper(t *testing.T) {
	dir := os.Getenv("MARKVIEW_RUNTIME_LOCK_DIR")
	if dir == "" {
		t.Skip("helper process only")
	}
	if _, err := LockRuntime(dir); err != nil {
		os.Exit(3)
	}
	time.Sleep(time.Minute)
}
