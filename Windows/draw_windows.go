package main

import (
	"fmt"
	"syscall"
	"unsafe"
)

func petIcon() uintptr {
	var frames [4 * W * H]byte
	if liveCycleDecoder.cycle(0, 0, 0, frames[:]) != nil {
		return call(u, "LoadIconW", 0, 32512)
	}
	const size = 32
	var bits [size * size]uint32
	var mask [size * 4]byte
	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			v := byte(0)
			if y >= 2 && y < 30 {
				v = frames[(y-2)*W+x]
			}
			if v == 0 {
				mask[y*4+x/8] |= 1 << uint(7-x%8)
			} else {
				bits[y*size+x] = 0xff000000 | lib.Palette[v]
			}
		}
	}
	icon := call(u, "CreateIcon", inst, 32, 32, 1, 32, ptr(&mask[0]), ptr(&bits[0]))
	if icon == 0 {
		return call(u, "LoadIconW", 0, 32512)
	}
	return icon
}

var colors [2]frameColors

// These are synchronous Win32 paint calls with fixed signatures. Retain the
// original absolute system DLLs and convert each Go pointer directly in the
// LazyProc.Call expression (the runtime's uintptr-escape call contract).
var (
	paintBeginProc      = u.NewProc("BeginPaint")
	paintEndProc        = u.NewProc("EndPaint")
	paintClientRectProc = u.NewProc("GetClientRect")
	paintStretchModeProc = g.NewProc("SetStretchBltMode")
	paintStretchBitsProc = g.NewProc("StretchDIBits")
)

// StretchDIBits takes a read-only BITMAPINFO. Every sprite has this same
// top-down 32-bit source layout; neither window size nor pose changes it.
var spriteBitmapInfo = bmp{Size: 40, Width: W, Height: -H, Planes: 1, Bits: 32}

func fill(dc uintptr, r rect, rgb uint32) {
	b := call(g, "CreateSolidBrush", uintptr(rgb))
	call(u, "FillRect", dc, ptr(&r), b)
	call(g, "DeleteObject", b)
}
func bgr(v uint32) uint32 { return v>>16 | (v & 0xff00) | ((v & 255) << 16) }
func refreshCardMaterial() {
	if card == 0 {
		return
	}
	var hc struct {
		Size, Flags uint32
		Scheme      uintptr
	}
	hc.Size = uint32(unsafe.Sizeof(hc))
	high := call(u, "SystemParametersInfoW", 0x42, uintptr(hc.Size), ptr(&hc), 0) != 0 && hc.Flags&1 != 0
	var transparency uint32 = 1
	var cb uint32 = 4
	call(adv, "RegGetValueW", 0x80000001, txt("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"), txt("EnableTransparency"), 0x10, 0, ptr(&transparency), ptr(&cb))
	alpha := uintptr(235)
	if high || transparency == 0 {
		alpha = 255
	}
	call(u, "SetLayeredWindowAttributes", card, 0, alpha, 2)
}
func darkTheme() bool {
	key := ws("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize")
	n := ws("AppsUseLightTheme")
	var val uint32 = 1
	var cb uint32 = 4
	return call(adv, "RegGetValueW", 0x80000001, ptr(key), ptr(n), 0x10, 0, ptr(&val), ptr(&cb)) == 0 && val == 0
}
func paintWindow(h uintptr, i int) {
	var ps paint
	dc, _, _ := paintBeginProc.Call(h, uintptr(unsafe.Pointer(&ps)))
	if dc == 0 {
		return
	}
	defer func() { paintEndProc.Call(h, uintptr(unsafe.Pointer(&ps))) }()
	drawContent(h, dc, i)
}
func drawContent(h, dc uintptr, i int) {
	var r rect
	paintClientRectProc.Call(h, uintptr(unsafe.Pointer(&r)))
	if i >= 0 {
		pixels := colors[i].pixels(cached[i][:], scene.Pets[i].Frame)
		paintStretchModeProc.Call(dc, 3)
		paintStretchBitsProc.Call(dc, 0, 0, uintptr(r.R), uintptr(r.B), 0, 0, W, H, uintptr(unsafe.Pointer(&pixels[0])), uintptr(unsafe.Pointer(&spriteBitmapInfo)), 0, 0xcc0020)
		return
	}
	dark := darkTheme()
	bg, fg, muted, accent := uintColors()
	if dark {
		bg, fg, muted, accent = 0x23252a, 0xe5e6ee, 0xa2a5b1, 0xb7a2e1
	}
	// Follow Windows' high contrast colors rather than depending on tint for meaning.
	var hc struct {
		Size, Flags uint32
		Scheme      uintptr
	}
	hc.Size = uint32(unsafe.Sizeof(hc))
	if call(u, "SystemParametersInfoW", 0x42, uintptr(hc.Size), ptr(&hc), 0) != 0 && hc.Flags&1 != 0 {
		bg = bgr(uint32(call(u, "GetSysColor", 5)))
		fg = bgr(uint32(call(u, "GetSysColor", 8)))
		muted = fg
		accent = fg
	}
	fill(dc, r, bgr(bg))
	call(g, "SetBkMode", dc, 1)
	s := float64(r.R) / 200
	px := func(v int) int32 { return int32(float64(v)*s + .5) }
	font := call(g, "CreateFontW", uintptr(-px(13)), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, txt("Segoe UI"))
	old := call(g, "SelectObject", dc, font)
	text := func(str string, x, y, limit int, c uint32, align uintptr) {
		rec := rect{px(x), px(y), px(limit), px(y + 19)}
		call(g, "SetTextColor", dc, uintptr(bgr(c)))
		v := syscall.StringToUTF16(str)
		call(u, "DrawTextW", dc, ptr(&v[0]), uintptr(len(v)-1), ptr(&rec), 0x800|0x20|0x4|align)
	}
	text(lang("PC vitals", "电脑状态"), 12, 6, 190, fg, 0)
	labels := []string{"CPU", lang("Memory", "内存"), vit.Power}
	values := []float64{vit.CPU, vit.Mem, vit.Battery}
	for n, v := range values {
		y := 29 + n*28
		text(labels[n], 12, y, 130, muted, 0)
		str := percent(v)
		if n == 1 && vit.Total > 0 {
			str = fmt.Sprintf("%.1f / %.1f GiB", float64(vit.Used)/(1<<30), float64(vit.Total)/(1<<30))
		}
		text(str, 65, y, 188, fg, 2)
		if v >= 0 {
			rr := rect{px(12), px(y + 19), px(188), px(y + 21)}
			fill(dc, rr, bgr(muted))
			rr.R = rr.L + int32(float64(rr.R-rr.L)*v/100)
			fill(dc, rr, bgr(accent))
		}
	}
	call(g, "SelectObject", dc, old)
	call(g, "DeleteObject", font)
}
func uintColors() (uint32, uint32, uint32, uint32) { return 0xf8f7fb, 0x303039, 0x696a76, 0x766297 }
