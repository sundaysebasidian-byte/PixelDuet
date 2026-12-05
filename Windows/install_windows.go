package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

const journalName = "install-in-progress.json"

type transaction struct{ Previous, Next string }

func digestFile(path string) (string, error) {
	f, e := os.Open(path)
	if e != nil {
		return "", e
	}
	defer f.Close()
	h := sha256.New()
	if _, e = io.Copy(h, f); e != nil {
		return "", e
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}
func saveJournal(root string, j transaction) error {
	b, _ := json.Marshal(j)
	f, e := os.CreateTemp(root, "journal-*.tmp")
	if e != nil {
		return e
	}
	name := f.Name()
	defer os.Remove(name)
	if _, e = f.Write(b); e == nil {
		e = f.Sync()
	}
	end := f.Close()
	if e != nil {
		return e
	}
	if end != nil {
		return end
	}
	return os.Rename(name, filepath.Join(root, journalName))
}
func rollback(root string, j transaction) error {
	target := filepath.Join(root, "PixelDuet.exe")
	bak := target + ".previous"
	active, e := digestFile(target)
	if errors.Is(e, os.ErrNotExist) && j.Previous != "" {
		saved, readErr := digestFile(bak)
		if readErr != nil || saved != j.Previous {
			return errors.New("installation path absent and backup did not verify")
		}
		// MoveFileW without REPLACE_EXISTING refuses to clobber a concurrently created file.
		a, _ := syscall.UTF16PtrFromString(bak)
		b, _ := syscall.UTF16PtrFromString(target)
		ok, _, moveErr := k.NewProc("MoveFileW").Call(uintptr(unsafe.Pointer(a)), uintptr(unsafe.Pointer(b)))
		if ok == 0 {
			return fmt.Errorf("restore missing installation: %w", moveErr)
		}
		active, e = digestFile(target)
	}
	if e != nil && !(j.Previous == "" && errors.Is(e, os.ErrNotExist)) {
		return fmt.Errorf("read current installation: %w", e)
	}
	if active != j.Previous {
		if active != j.Next {
			return errors.New("current installation changed independently; left intact")
		}
		if j.Previous == "" {
			if e = os.Remove(target); e != nil {
				return e
			}
		} else {
			saved, e := digestFile(bak)
			if e != nil {
				return fmt.Errorf("read backup: %w", e)
			}
			if saved != j.Previous {
				return errors.New("backup did not match the original installation")
			}
			if e = replaceWindowsFile(target, bak, ""); e != nil {
				return fmt.Errorf("restore backup: %w", e)
			}
			got, e := digestFile(target)
			if e != nil || got != j.Previous {
				return errors.New("restored bytes did not verify")
			}
		}
	}
	return os.Remove(filepath.Join(root, journalName))
}

type launchCheck struct {
	err     error
	stopped bool
}

func deploy(root, image, expected string, launch func(string) launchCheck) error {
	target := filepath.Join(root, "PixelDuet.exe")
	journal := filepath.Join(root, journalName)
	if _, e := os.Stat(journal); e == nil {
		return errors.New("an earlier installation was interrupted; use Recover Pixel Duet before trying again")
	} else if !errors.Is(e, os.ErrNotExist) {
		return e
	}
	actual, e := digestFile(image)
	if e != nil || actual != expected {
		return errors.New("staged image changed")
	}
	previous, e := digestFile(target)
	if e != nil && !errors.Is(e, os.ErrNotExist) {
		return e
	}
	j := transaction{previous, expected}
	if e = saveJournal(root, j); e != nil {
		return e
	}
	if previous != "" {
		e = replaceWindowsFile(target, image, target+".previous")
	} else {
		e = os.Rename(image, target)
	}
	if e != nil {
		// ReplaceFileW has specific partial-failure dispositions. Keep the journal
		// unless the canonical image is proven to be the untouched original.
		got, inspect := digestFile(target)
		if (inspect == nil && got == previous) || (previous == "" && errors.Is(inspect, os.ErrNotExist)) {
			if cleanup := os.Remove(journal); cleanup != nil {
				return fmt.Errorf("replace: %v; journal cleanup: %w", e, cleanup)
			}
		}
		return fmt.Errorf("installation could not replace the image: %w", e)
	}
	check := launch(target)
	if check.err != nil {
		if !check.stopped {
			return fmt.Errorf("new process did not stop; previous copy and journal preserved: %w", check.err)
		}
		if r := rollback(root, j); r != nil {
			return fmt.Errorf("launch: %v; recovery: %w", check.err, r)
		}
		return fmt.Errorf("new process was not ready; previous installation restored: %w", check.err)
	}
	if e = os.Remove(journal); e != nil {
		return fmt.Errorf("application is running but installation journal could not be finalized: %w", e)
	}
	return nil
}
func visibleResponsiveWindow(pid int, name string, visible bool) bool {
	h := call(u, "FindWindowW", txt("PixelDuet.Win32.Desktop"), txt(name))
	if h == 0 {
		return false
	}
	var found uint32
	call(u, "GetWindowThreadProcessId", h, ptr(&found))
	if int(found) != pid {
		return false
	}
	if visible && call(u, "IsWindowVisible", h) == 0 {
		return false
	}
	var result uintptr
	return call(u, "SendMessageTimeoutW", h, 0, 0, 0, 0x22, 220, ptr(&result)) != 0
}
func launchAndCheck(target string) launchCheck {
	cmd := exec.Command(target)
	if e := cmd.Start(); e != nil {
		return launchCheck{e, true}
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	var readySince time.Time
	deadline := time.Now().Add(16 * time.Second)
	pid := cmd.Process.Pid
	for time.Now().Before(deadline) {
		select {
		case <-done:
			return launchCheck{errors.New("process exited before the desktop was ready"), true}
		case <-time.After(120 * time.Millisecond):
		}
		ok := visibleResponsiveWindow(pid, "PixelDuet.Controller", false) && visibleResponsiveWindow(pid, "Pixel Duet · Orange", true) && visibleResponsiveWindow(pid, "Pixel Duet · Cat", true)
		if !ok {
			readySince = time.Time{}
			continue
		}
		if readySince.IsZero() {
			readySince = time.Now()
		}
		if time.Since(readySince) >= 2200*time.Millisecond {
			select {
			case <-done:
				return launchCheck{errors.New("process exited during startup"), true}
			default:
				return launchCheck{}
			}
		}
	}
	// Terminate only the process this installation started. Never terminate an existing session.
	err := cmd.Process.Kill()
	select {
	case <-done:
		return launchCheck{errors.New("desktop readiness timed out"), true}
	case <-time.After(3 * time.Second):
		return launchCheck{fmt.Errorf("readiness timed out; child termination status: %v", err), false}
	}
}
func installationLock() (func(), error) {
	n, _, s := k.NewProc("CreateMutexW").Call(0, 1, uintptr(unsafe.Pointer(ws("Local\\PixelDuet.Windows.InstallTransaction"))))
	if n == 0 {
		return nil, s
	}
	if s == syscall.Errno(183) {
		call(k, "CloseHandle", n)
		return nil, errors.New("another installation is running")
	}
	return func() { call(k, "CloseHandle", n) }, nil
}
func manualInstall() error {
	release, e := installationLock()
	if e != nil {
		return e
	}
	defer release()
	if call(u, "FindWindowW", txt("PixelDuet.Win32.Desktop"), txt("PixelDuet.Controller")) != 0 {
		return errors.New("quit Pixel Duet from the notification area before installing")
	}
	root := dir()
	if e = os.MkdirAll(root, 0700); e != nil {
		return e
	}
	src, e := os.Executable()
	if e != nil {
		return e
	}
	target := filepath.Join(root, "PixelDuet.exe")
	if strings.EqualFold(src, target) {
		return errors.New("run install.cmd from the extracted download")
	}
	sum, e := digestFile(src)
	if e != nil {
		return e
	}
	f, e := os.CreateTemp(root, "manual-*.exe")
	if e != nil {
		return e
	}
	name := f.Name()
	f.Close()
	defer os.Remove(name)
	if e = copyExe(src, name); e != nil {
		return e
	}
	return deploy(root, name, sum, launchAndCheck)
}
func interruptedRecovery() error {
	release, e := installationLock()
	if e != nil {
		return e
	}
	defer release()
	if call(u, "FindWindowW", txt("PixelDuet.Win32.Desktop"), txt("PixelDuet.Controller")) != 0 {
		return errors.New("quit Pixel Duet before recovery")
	}
	root := dir()
	data, e := os.ReadFile(filepath.Join(root, journalName))
	if e != nil {
		return fmt.Errorf("no readable interrupted installation: %w", e)
	}
	var j transaction
	if e = json.Unmarshal(data, &j); e != nil {
		return e
	}
	next, e := hex.DecodeString(j.Next)
	if e != nil || len(next) != 32 {
		return errors.New("invalid recovery record")
	}
	if j.Previous != "" {
		p, e := hex.DecodeString(j.Previous)
		if e != nil || len(p) != 32 {
			return errors.New("invalid old-version fingerprint")
		}
	}
	return rollback(root, j)
}
