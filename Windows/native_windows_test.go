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
