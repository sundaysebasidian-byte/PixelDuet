package main

import (
	"runtime"
	"syscall"
	"unsafe"
)

var u = syscall.NewLazyDLL("user32.dll")
var k = syscall.NewLazyDLL("kernel32.dll")
var g = syscall.NewLazyDLL("gdi32.dll")
var shell = syscall.NewLazyDLL("shell32.dll")
var shcore = syscall.NewLazyDLL("shcore.dll")
var adv = syscall.NewLazyDLL("advapi32.dll")
var api = map[string]*syscall.LazyProc{}

func call(d *syscall.LazyDLL, n string, args ...any) uintptr {
	p := api[n]
	if p == nil {
		p = d.NewProc(n)
		api[n] = p
	}
	var params [16]uintptr
	var pin runtime.Pinner
	for i, arg := range args {
		switch x := arg.(type) {
		case int:
			params[i] = uintptr(x)
		case uintptr:
			params[i] = x
		case unsafe.Pointer:
			pin.Pin(x)
			params[i] = uintptr(x)
		default:
			panic("unsupported Win32 argument to " + n)
		}
	}
	v, _, _ := p.Call(params[:len(args)]...)
	pin.Unpin()
	runtime.KeepAlive(args)
	return v
}
func ptr[T any](v *T) unsafe.Pointer { return unsafe.Pointer(v) }
func ws(s string) *uint16 {
	v, e := syscall.UTF16PtrFromString(s)
	if e != nil {
		panic(e)
	}
	return v
}
func txt(s string) unsafe.Pointer { return ptr(ws(s)) }

type point struct{ X, Y int32 }
type rect struct{ L, T, R, B int32 }
type msg struct {
	H       uintptr
	M       uint32
	W, L    uintptr
	Time    uint32
	Pt      point
	Private uint32
}
type wc struct {
	Size, Style                        uint32
	Proc                               uintptr
	ClassExtra, WndExtra               int32
	Instance, Icon, Cursor, Background uintptr
	Menu, Name                         *uint16
	SmallIcon                          uintptr
}
type paint struct {
	DC           uintptr
	Erase        int32
	R            rect
	Restore, Inc int32
	Reserve      [32]byte
}
type bmp struct {
	Size            uint32
	Width, Height   int32
	Planes, Bits    uint16
	Compress, Image uint32
	XP, YP          int32
	Used, Important uint32
}
type mi struct {
	Size          uint32
	Monitor, Work rect
	Flags         uint32
}
type notify struct {
	Size                uint32
	Window              uintptr
	ID, Flags, Callback uint32
	Icon                uintptr
	Tip                 [128]uint16
	State, Mask         uint32
	Info                [256]uint16
	Version             uint32
	Title               [64]uint16
	InfoFlags           uint32
	GUID                [16]byte
	Balloon             uintptr
}

func cursor() point        { var p point; call(u, "GetCursorPos", ptr(&p)); return p }
func pack(p point) uintptr { return uintptr(uint64(uint32(p.X)) | uint64(uint32(p.Y))<<32) }
func monitor(p point) (rect, float64) {
	m := call(u, "MonitorFromPoint", pack(p), 2)
	var inf mi
	inf.Size = uint32(unsafe.Sizeof(inf))
	if call(u, "GetMonitorInfoW", m, ptr(&inf)) == 0 {
		return rect{0, 0, int32(call(u, "GetSystemMetrics", 0)), int32(call(u, "GetSystemMetrics", 1))}, 1
	}
	dpi := uint32(96)
	var dy uint32
	if shcore.NewProc("GetDpiForMonitor").Find() == nil {
		call(shcore, "GetDpiForMonitor", m, 0, ptr(&dpi), ptr(&dy))
	}
	return inf.Work, float64(dpi) / 96
}
func bounded(v, lo, hi int32) int32 {
	if v < lo {
		return lo
	}
	if hi < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}
func redraw(h uintptr) { call(u, "InvalidateRect", h, 0, 0) }
func window(h uintptr, x, y, w, hg int32) {
	call(u, "SetWindowPos", h, ^uintptr(0), uintptr(x), uintptr(y), uintptr(w), uintptr(hg), 0x10|0x40)
}
func hide(h uintptr) { call(u, "ShowWindow", h, 0) }
func popup(title, text string, flags uintptr) int {
	return int(call(u, "MessageBoxW", 0, txt(text), txt(title), flags))
}
func zh() bool { return call(k, "GetUserDefaultUILanguage")&0x3ff == 4 }
func lang(en, cn string) string {
	if zh() {
		return cn
	}
	return en
}
func appendItem(m uintptr, id int, name string, checked bool) {
	flags := uintptr(0)
	if checked {
		flags = 8
	}
	call(u, "AppendMenuW", m, flags, uintptr(id), txt(name))
}
func sub(m uintptr, name string) uintptr {
	h := call(u, "CreatePopupMenu")
	call(u, "AppendMenuW", m, 0x10, h, txt(name))
	return h
}
func sep(m uintptr)                         { call(u, "AppendMenuW", m, 0x800, 0, 0) }
func setAccessibleText(h uintptr, s string) { call(u, "SetWindowTextW", h, txt(s)) }
