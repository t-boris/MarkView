package localserver

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

// The app gives each server launch a private directory named mvt-<uuid> under one parent in Application Support. That
// directory holds the TLS identity the app's requests need for as long as the server runs; macOS removes files from /tmp
// that were not touched for a few days, so it is not kept there (BUG-142). The server holds an exclusive lock on its
// directory for its whole life, and a later launch removes only the sibling directories whose lock nobody holds.

const runtimeLockName = "server.lock"

// unlockedRuntimeGrace protects a directory whose server is still starting: it may not hold its lock yet.
const unlockedRuntimeGrace = 10 * time.Minute

// IsRuntimeName reports whether name is an app-generated runtime directory name.
func IsRuntimeName(name string) bool {
	return strings.HasPrefix(name, "mvt-") && len(name) > len("mvt-") && !strings.ContainsAny(name, `/\`)
}

// LockRuntime takes the lifetime lock of dir. The returned file must stay open while the server runs; the lock ends with
// the process, however it ends.
func LockRuntime(dir string) (*os.File, error) {
	file, err := os.OpenFile(filepath.Join(dir, runtimeLockName), os.O_RDWR|os.O_CREATE, 0600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(file.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		_ = file.Close()
		return nil, fmt.Errorf("runtime directory is in use: %w", err)
	}
	return file, nil
}

// UnlockRuntime ends the lock taken by LockRuntime and removes its file.
func UnlockRuntime(lock *os.File) {
	if lock == nil {
		return
	}
	_ = os.Remove(lock.Name())
	_ = lock.Close()
}

// SweepStaleRuntimes removes the runtime directories beside keep whose server no longer runs, and returns them.
func SweepStaleRuntimes(keep string, now time.Time) []string {
	parent := filepath.Dir(keep)
	entries, err := os.ReadDir(parent)
	if err != nil {
		return nil
	}
	var removed []string
	for _, entry := range entries {
		path := filepath.Join(parent, entry.Name())
		// A symbolic link is never a directory entry here, so nothing outside parent is followed.
		if !entry.IsDir() || !IsRuntimeName(entry.Name()) || path == keep || !abandoned(path, now) {
			continue
		}
		if os.RemoveAll(path) == nil {
			removed = append(removed, path)
		}
	}
	return removed
}

// abandoned reports whether dir was left by a server that is gone: nobody holds its lock, and it is old enough not to
// belong to a server that is starting.
func abandoned(dir string, now time.Time) bool {
	info, err := os.Lstat(dir)
	if err != nil || now.Sub(info.ModTime()) < unlockedRuntimeGrace {
		return false
	}
	lock, err := os.OpenFile(filepath.Join(dir, runtimeLockName), os.O_RDWR, 0)
	if err != nil {
		return errors.Is(err, fs.ErrNotExist)
	}
	defer lock.Close()
	return syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) == nil
}
