package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var updates = make(chan updateResult, 1)

type updateResult struct {
	manual bool
	env    []byte
	m      manifest
	err    error
	staged bool
}

var updating bool

func scheduleUpdates() {
	call(u, "KillTimer", ctl, 2)
	if pref.Automatic {
		weeklyUpdate()
		call(u, "SetTimer", ctl, 2, 3600000, 0)
	}
}
func weeklyUpdate() {
	if weeklyUpdateDue(dir(), time.Now()) {
		startUpdate(false)
	}
}
func installed() bool {
	exe, e := os.Executable()
	return e == nil && strings.EqualFold(filepath.Clean(exe), filepath.Join(dir(), "PixelDuet.exe"))
}
func startUpdate(manual bool) {
	if updating {
		return
	}
	if updatePublicKey == "" {
		if manual {
			if popup("Pixel Duet", lang("This copy is not enrolled for signed updates. Open the official releases page?", "此副本尚未启用签名更新。打开官方发布页？"), 4) == 6 {
				call(shell, "ShellExecuteW", 0, txt("open"), txt(repo+"/releases"), 0, 0, 1)
			}
		}
		return
	}
	updating = true
	go func() {
		r := updateResult{manual: manual}
		f, e := fetch(channel)
		if e == nil {
			r.env, e = io.ReadAll(io.LimitReader(f, 65537))
			f.Close()
			if len(r.env) > 65536 {
				e = errors.New("manifest too large")
			}
		}
		if e == nil {
			r.m, e = unpack(r.env, updatePublicKey)
		}
		r.err = e
		publishUpdateResult(r)
	}()
}

// Keep receipt I/O off the UI thread. A verified feed alone is not a
// completed installed newer-build check: its download can still fail.
func publishUpdateResult(r updateResult) {
	_ = recordCompletedWeeklyCheck(dir(), time.Now(), r.err, r.m.Build > currentBuild, installed(), r.staged)
	updates <- r
	syscall.NewLazyDLL("user32.dll").NewProc("PostMessageW").Call(ctl, 0x8022, 0, 0)
}
func stage(r updateResult) error {
	f, e := fetch(r.m.url())
	if e != nil {
		return e
	}
	defer f.Close()
	p := filepath.Join(dir(), "pending.exe")
	out, e := os.CreateTemp(dir(), "download-*.tmp")
	if e != nil {
		return e
	}
	name := out.Name()
	defer os.Remove(name)
	e = verifyContent(f, r.m, out)
	closeErr := out.Close()
	if e != nil {
		return e
	}
	if closeErr != nil {
		return closeErr
	}
	if e = os.Rename(name, p); e != nil {
		return e
	}
	return os.WriteFile(filepath.Join(dir(), "pending.json"), r.env, 0600)
}
func finishUpdate() {
	var r updateResult
	select {
	case r = <-updates:
	default:
		return
	}
	updating = false
	if r.err != nil {
		if r.manual {
			popup("Pixel Duet", lang("Update unavailable: ", "暂时无法更新：")+r.err.Error(), 0x30)
		}
		return
	}
	if r.m.Build <= currentBuild {
		if r.manual {
			popup("Pixel Duet", lang("You have the latest Windows version.", "已是最新 Windows 版。"), 0)
		}
		return
	}
	if !installed() {
		if popup("Pixel Duet", lang("A new version is available. This is a portable copy. Open the official download page?", "有新版本。当前为便携版，是否打开官方下载页？"), 4) == 6 {
			call(shell, "ShellExecuteW", 0, txt("open"), txt(repo+"/releases/tag/windows-v"+r.m.Version), 0, 0, 1)
		}
		return
	}
	if !r.staged {
		updating = true
		go func() {
			r.err = stage(r)
			r.staged = true
			publishUpdateResult(r)
		}()
		return
	}
	if popup("Pixel Duet", fmt.Sprintf(lang("Version %s is ready. Install and restart?", "%s 版已准备好，安装并重启？"), r.m.Version), 4) != 6 {
		return
	}
	// A helper is a disposable copy of this currently running trusted executable.
	self, _ := os.Executable()
	helper := filepath.Join(dir(), "update-helper.exe")
	e := copyExe(self, helper)
	if e == nil {
		e = exec.Command(helper, "--apply", strconv.Itoa(os.Getpid())).Start()
	}
	if e != nil {
		popup("Pixel Duet", e.Error(), 0x30)
		return
	}
	call(u, "PostQuitMessage", 0)
}
func copyExe(from, to string) error {
	src, e := os.Open(from)
	if e != nil {
		return e
	}
	defer src.Close()
	tmp, e := os.CreateTemp(filepath.Dir(to), "image-*.tmp")
	if e != nil {
		return e
	}
	name := tmp.Name()
	defer os.Remove(name)
	_, e = io.Copy(tmp, src)
	if e == nil {
		e = tmp.Sync()
	}
	end := tmp.Close()
	if e != nil {
		return e
	}
	if end != nil {
		return end
	}
	return os.Rename(name, to)
}
func apply(pid int) error {
	if pid <= 0 {
		return errors.New("invalid parent process")
	}
	unlock, lockErr := installationLock()
	if lockErr != nil {
		return lockErr
	}
	defer unlock()
	root := dir()
	self, _ := os.Executable()
	if !strings.EqualFold(self, filepath.Join(root, "update-helper.exe")) {
		return errors.New("unexpected helper location")
	}
	env, e := os.ReadFile(filepath.Join(root, "pending.json"))
	if e != nil {
		return e
	}
	m, e := unpack(env, updatePublicKey)
	if e != nil {
		return e
	}
	if m.Build <= currentBuild {
		return errors.New("non-increasing build")
	}
	pending := filepath.Join(root, "pending.exe")
	f, e := os.Open(pending)
	if e != nil {
		return e
	}
	defer f.Close()
	// Verify into a fresh image, not by path followed by reopening the staged file.
	out, e := os.CreateTemp(root, "verified-*.exe")
	if e != nil {
		return e
	}
	defer os.Remove(out.Name())
	e = verifyContent(f, m, out)
	if e == nil {
		e = out.Sync()
	}
	end := out.Close()
	if e != nil {
		return e
	}
	if end != nil {
		return end
	}
	proc := call(k, "OpenProcess", 0x00100000, 0, uintptr(pid))
	if proc != 0 {
		wait := call(k, "WaitForSingleObject", proc, 15000)
		call(k, "CloseHandle", proc)
		if wait != 0 {
			return errors.New("running application did not exit")
		}
	}
	if e = deploy(root, out.Name(), strings.ToLower(m.SHA256), launchAndCheck); e != nil {
		return e
	}
	f.Close()
	os.Remove(pending)
	os.Remove(filepath.Join(root, "pending.json"))
	return nil
}

// ReplaceFile commits image and backup together; launch failures restore the old image.
func replaceWindowsFile(target, replacement, backup string) error {
	dst, err := syscall.UTF16PtrFromString(target)
	if err != nil {
		return err
	}
	src, err := syscall.UTF16PtrFromString(replacement)
	if err != nil {
		return err
	}
	var bak *uint16
	if backup != "" {
		bak, err = syscall.UTF16PtrFromString(backup)
		if err != nil {
			return err
		}
	}
	ok, _, err := k.NewProc("ReplaceFileW").Call(uintptr(unsafe.Pointer(dst)), uintptr(unsafe.Pointer(src)), uintptr(unsafe.Pointer(bak)), 0, 0, 0)
	if ok == 0 {
		return err
	}
	return nil
}
func handleCommand() bool {
	if len(os.Args) == 1 || (len(os.Args) == 2 && os.Args[1] == "--show-stats") {
		return false
	}
	if len(os.Args) == 2 && (os.Args[1] == "--install" || os.Args[1] == "--recover") {
		var e error
		if os.Args[1] == "--install" {
			e = manualInstall()
		} else {
			e = interruptedRecovery()
		}
		if e != nil {
			popup("Pixel Duet", e.Error(), 0x30)
			os.Exit(1)
		}
		return true
	}
	if len(os.Args) == 2 && os.Args[1] == "--version" {
		fmt.Println(version)
		return true
	}
	if len(os.Args) == 3 && os.Args[1] == "--apply" {
		id, e := strconv.Atoi(os.Args[2])
		if e == nil {
			e = apply(id)
		}
		if e != nil {
			popup("Pixel Duet", e.Error(), 0x30)
		}
		return true
	}
	return true
}
