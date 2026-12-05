package main

import (
	"os"
	"path/filepath"
	"testing"
	"time"
	"unsafe"
)

func TestWindowsStructureLayout(t *testing.T) {
	if unsafe.Sizeof(uintptr(0)) != 8 {
		t.Skip("x64 supported")
	}
	for _, s := range []struct {
		name       string
		have, want uintptr
	}{
		{"window class", unsafe.Sizeof(wc{}), 80}, {"native message", unsafe.Sizeof(msg{}), 48}, {"paint", unsafe.Sizeof(paint{}), 72}, {"tray icon", unsafe.Sizeof(notify{}), 976}, {"top-down bitmap", unsafe.Sizeof(bmp{}), 40}, {"memory", unsafe.Sizeof(memstat{}), 64}, {"power", unsafe.Sizeof(power{}), 12}} {
		if s.have != s.want {
			t.Fatal(s.name, s.have, s.want)
		}
	}
}
func TestNativeReadings(t *testing.T) {
	oldStamp = time.Time{}
	a := readVitals()
	time.Sleep(180 * time.Millisecond)
	b := readVitals()
	if a.CPU != -1 || b.CPU < 0 || b.CPU > 100 || b.Total == 0 || b.Used > b.Total || b.Mem < 0 || b.Mem > 100 {
		t.Fatalf("native sample: %#v %#v", a, b)
	}
	if b.Battery < -1 || b.Battery > 100 {
		t.Fatal(b.Battery)
	}
}
func TestAtomicUpgradeAndRollback(t *testing.T) {
	d := t.TempDir()
	old, next, bak := filepath.Join(d, "installed.fixture"), filepath.Join(d, "next.fixture"), filepath.Join(d, "previous.fixture")
	os.WriteFile(old, []byte("old"), 0600)
	os.WriteFile(next, []byte("new"), 0600)
	if e := replaceWindowsFile(old, next, bak); e != nil {
		t.Fatal(e)
	}
	for f, w := range map[string]string{old: "new", bak: "old"} {
		b, e := os.ReadFile(f)
		if e != nil || string(b) != w {
			t.Fatal(f, w, e)
		}
	}
	if e := replaceWindowsFile(old, bak, ""); e != nil {
		t.Fatal(e)
	}
	b, _ := os.ReadFile(old)
	if string(b) != "old" {
		t.Fatal("rollback")
	}
}

// These deliberately bad executables are copies of the TEST binary. No fault
// injection flags or environment variables exist in the shipped application.
func TestMain(m *testing.M) {
	switch os.Getenv("PIXELDUET_TEST_BAD_CHILD") {
	case "exit":
		os.Exit(29)
	case "hang":
		time.Sleep(time.Minute)
		os.Exit(30)
	}
	os.Exit(m.Run())
}
func TestRealChildFailureRestoresOriginalBytes(t *testing.T) {
	for _, fault := range []string{"exit", "hang"} {
		t.Run(fault, func(t *testing.T) {
			root := t.TempDir()
			old := filepath.Join(root, "PixelDuet.exe")
			if e := os.WriteFile(old, []byte("known previous bytes"), 0600); e != nil {
				t.Fatal(e)
			}
			expected, _ := digestFile(old)
			self, _ := os.Executable()
			stage := filepath.Join(root, "candidate.exe")
			if e := copyExe(self, stage); e != nil {
				t.Fatal(e)
			}
			hash, _ := digestFile(stage)
			t.Setenv("PIXELDUET_TEST_BAD_CHILD", fault)
			err := deploy(root, stage, hash, launchAndCheck)
			got, e := digestFile(old)
			if err == nil || e != nil || got != expected {
				t.Fatalf("failure not rolled back: %s %v %v", got, err, e)
			}
			if _, e = os.Stat(filepath.Join(root, journalName)); !os.IsNotExist(e) {
				t.Fatal("rollback journal not retired", e)
			}
		})
	}
}
func TestInterruptedRecoveryNeverClobbersUnknownImage(t *testing.T) {
	root := t.TempDir()
	old := filepath.Join(root, "PixelDuet.exe")
	backup := old + ".previous"
	os.WriteFile(backup, []byte("original"), 0600)
	orig, _ := digestFile(backup)
	os.WriteFile(old, []byte("external replacement"), 0600)
	j := transaction{orig, "not-the-current-file"}
	saveJournal(root, j)
	if rollback(root, j) == nil {
		t.Fatal("foreign image overwritten")
	}
	if e := os.Remove(old); e != nil {
		t.Fatal(e)
	}
	if e := rollback(root, j); e != nil {
		t.Fatal(e)
	}
	hv, _ := digestFile(old)
	if hv != orig {
		t.Fatal("previous image not recovered")
	}
}
func TestNextUpgradeReplacesExistingBackup(t *testing.T) {
	root := t.TempDir()
	target := filepath.Join(root, "main")
	bak := target + ".previous"
	os.WriteFile(target, []byte("two"), 0600)
	os.WriteFile(bak, []byte("one"), 0600)
	stage := filepath.Join(root, "three")
	os.WriteFile(stage, []byte("three"), 0600)
	if e := replaceWindowsFile(target, stage, bak); e != nil {
		t.Fatal(e)
	}
	for f, expect := range map[string]string{target: "three", bak: "two"} {
		s, e := os.ReadFile(f)
		if e != nil || string(s) != expect {
			t.Fatalf("%s: %q, %v", f, s, e)
		}
	}
}
