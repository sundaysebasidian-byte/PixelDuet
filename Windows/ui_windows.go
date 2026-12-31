package main

import (
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"runtime"
	"syscall"
	"time"
	"unsafe"
)

type settings struct {
	Position          bool
	X, Y              int32
	Outfits           [2]int
	Behavior          int
	Reduce, Automatic bool
}

func dir() string       { return filepath.Join(os.Getenv("LOCALAPPDATA"), "PixelDuet") }
func prefsPath() string { return filepath.Join(dir(), "preferences.json") }

var pref settings
var scene = NewScene()
var vit readings
var latch Latch
var ctl, card, inst, icon, taskbar uintptr
var pets [2]uintptr
var styles = (uintptr(0x80000000))
var ex = uintptr(0x08000000 | 0x80 | 0x8)
var activeCardPet int
var lastReaction time.Time
var ox, oy int32
var scale = 1.
var oldRects [2]rect
var cached [2][4 * H * W]byte
var liveCycleDecoder cycleDecoder // place() runs on the locked Win32 UI thread.
var keys = [2]int{-1, -1}
var shown = [2]int{-1, -1}
var down = -1
var single, drag, hidden, pinned, cardUp, manualReduce, sysReduce bool
var hot = -1
var holdStart, anchor, lastPtr point
var initialX, initialY, speedX, speedY float64
var sampleT time.Time
var lastTick = time.Now()
var hoverSince, leaveAt, lastVitals time.Time
var suspended bool
var rate uintptr
var quietParked bool
var autoRestMS uintptr
var autoRestCooldown float64
var reducedBeatMS uintptr
var reducedBeatLeft float64
var menuOpen bool

func loadPrefs() {
	data, _ := os.ReadFile(prefsPath())
	json.Unmarshal(data, &pref)
	for i, x := range pref.Outfits {
		if x < 0 || x >= len(lib.Looks) {
			pref.Outfits[i] = 0
		}
	}
	if pref.Behavior < 0 || pref.Behavior > 2 {
		pref.Behavior = 0
	}
	scene.Behavior = pref.Behavior
	manualReduce = pref.Reduce
}
func save() {
	pref.X = ox
	pref.Y = oy
	pref.Position = true
	pref.Reduce = manualReduce
	pref.Behavior = scene.Behavior
	data, _ := json.Marshal(pref)
	os.MkdirAll(dir(), 0700)
	tmp := prefsPath() + ".new"
	if os.WriteFile(tmp, data, 0600) == nil {
		os.Rename(tmp, prefsPath())
	}
}
func dim(v float64) int32 { return int32(math.Round(v * scale)) }
func setAnchor(x, y int32, p point) {
	r, s := monitor(p)
	scale = s
	ox = bounded(x, r.L, r.R-dim(stageW))
	oy = bounded(y, r.T, r.B-dim(stageH))
}
func home() {
	p := cursor()
	r, s := monitor(p)
	scale = s
	setAnchor(r.R-dim(stageW+12), r.B-dim(stageH+12), p)
}
func place() {
	if hidden {
		return
	}
	for i, p := range scene.Pets {
		r := rect{ox + dim(p.X), oy + dim(stageH-56-p.Y), dim(64), dim(56)}
		if r != oldRects[i] {
			window(pets[i], r.L, r.T, r.R, r.B)
			oldRects[i] = r
			if cardUp && pinned && activeCardPet == i {
				alignCard(i)
			}
		}
		key := pref.Outfits[i]*len(lib.Poses) + p.Pose
		if keys[i] != key {
			if err := liveCycleDecoder.cycle(i, pref.Outfits[i], p.Pose, cached[i][:]); err != nil {
				panic(err)
			}
			colors[i].invalidate()
			keys[i] = key
			shown[i] = -1
		}
		if shown[i] != p.Frame {
			shown[i] = p.Frame
			redraw(pets[i])
		}
	}
}
func sample() {
	vit = readVitals()
	lastVitals = time.Now()
	battery := -1.
	if vit.OnBattery {
		battery = vit.Battery
	}
	scene.Saving = vit.Saving || (battery >= 0 && battery <= 20)
	c := latch.sample(vit.CPU, vit.Mem, battery)
	if c != scene.Condition {
		scene.Condition = c
		if down < 0 && !scene.run {
			scene.rest()
			if c != 0 && !scene.Reduced && !scene.Saving && scene.Behavior != 1 && time.Since(lastReaction) >= 45*time.Second {
				lastReaction = time.Now()
				target := []string{"", "Cool-down fan", "Quiet company", "Battery break"}[c]
				for _, s := range lib.Scores {
					if s.Name == target {
						scene.start(s.Beats)
						break
					}
				}
			}
		}
	}
	if cardUp {
		updateCardTitle()
		redraw(card)
	}
}
func updateCardTitle() {
	setAccessibleText(card, fmt.Sprintf("Pixel Duet • CPU %s • %s %s • %s %s", percent(vit.CPU), lang("Memory", "内存"), percent(vit.Mem), vit.Power, percent(vit.Battery)))
}
func showCard(i int) {
	if hidden && !pinned {
		return
	}
	activeCardPet = i
	alignCard(i)
	cardUp = true
	refreshCardMaterial()
	updateCardTitle()
	redraw(card)
}
func alignCard(i int) {
	r := oldRects[i]
	p := point{r.L + r.R/2, r.T}
	area, s := monitor(p)
	w, h := int32(200*s), int32(120*s)
	x := bounded(p.X-w/2, area.L, area.R-w)
	y := p.Y - h - int32(7*s)
	if y < area.T {
		y = p.Y + r.B + int32(6*s)
	}
	y = bounded(y, area.T, area.B-h)
	window(card, x, y, w, h)
}
func closeCard() { hide(card); cardUp = false }
func systemMotion() {
	var anim int32 = 1
	call(u, "SystemParametersInfoW", 0x1042, 0, ptr(&anim), 0)
	sysReduce = anim == 0
	scene.Reduced = manualReduce || sysReduce
}
func canParkRest() bool {
	return !suspended && !hidden && !pinned && !cardUp && down < 0 &&
		hot < 0 && !drag
}

func canParkPinnedRest() bool {
	return pinnedRestAllowed(suspended, hidden, pinned, cardUp, down, drag, menuOpen)
}

func canParkQuiet() bool {
	return (canParkRest() || canParkPinnedRest()) && scene.quietParkable()
}

// Account for one armed, physically stationary rest interval before a
// display/motion policy change; never apply its elapsed time to a new beat.
func settleAutoplayRest(now time.Time) bool {
	if autoRestMS == 0 {
		return false
	}
	scene.finishAutoplayRest(now.Sub(lastTick).Seconds(), autoRestMS, autoRestCooldown)
	autoRestMS = 0
	autoRestCooldown = 0
	lastTick = now
	return true
}

// Rebase the previously armed static reduced-motion action before any new
// model policy or input. A canceled/replaced beat never inherits old time.
func settleReducedBeat(now time.Time) bool {
	if reducedBeatMS == 0 {
		return false
	}
	scene.finishReducedBeat(now.Sub(lastTick).Seconds(), reducedBeatMS, reducedBeatLeft)
	reducedBeatMS = 0
	reducedBeatLeft = 0
	lastTick = now
	return true
}

// External input/display events that end the stationary epoch must not wait
// for the distant vitals deadline. tick rebases the dormant sim clock.
func wakeQuietTimer() {
	if quietParked {
		tick()
	}
}

func tick() {
	now := time.Now()
	dt := now.Sub(lastTick).Seconds()
	settledAuto := settleAutoplayRest(now)
	settledReduced := settleReducedBeat(now)
	if settledAuto || settledReduced || (quietParked && !canParkQuiet()) {
		dt = 0
	}
	lastTick = now
	if suspended || (hidden && !pinned) {
		quietParked = false
		autoRestMS = 0
		autoRestCooldown = 0
		reducedBeatMS = 0
		reducedBeatLeft = 0
		if rate != 0 {
			call(u, "KillTimer", ctl, 1)
			rate = 0
		}
		return
	}
	if !hidden && !(drag && !single) {
		scene.tickTime(dt)
		place()
	}
	// When a vitals sample changes a pose/condition, retain the ordinary
	// short follow-up so place() cannot leave an old frame on screen.
	sampled := time.Since(lastVitals) > 12*time.Second || (vit.CPU < 0 && time.Since(lastVitals) > time.Second) || (cardUp && time.Since(lastVitals) > 2*time.Second)
	if sampled {
		sample()
	}
	// TrackMouseEvent may suppress leave notifications across non-activating layered
	// windows. Reconcile only while hovering or showing the transient card.
	if (cardUp || hot >= 0) && !pinned && down < 0 {
		h := call(u, "WindowFromPoint", pack(cursor()))
		switch {
		case h == pets[0] || h == pets[1]:
			i := 0
			if h == pets[1] {
				i = 1
			}
			if hot != i {
				hot = i
				hoverSince = now
			}
			leaveAt = time.Time{}
		case h == card && cardUp:
			hot = -1
			leaveAt = time.Time{}
		default:
			hot = -1
			if cardUp {
				if leaveAt.IsZero() {
					leaveAt = now.Add(230 * time.Millisecond)
				} else if !now.Before(leaveAt) {
					closeCard()
					leaveAt = time.Time{}
				}
			}
		}
	}
	if hot >= 0 && !cardUp && down < 0 && now.Sub(hoverSince) >= 350*time.Millisecond {
		showCard(hot)
	}
	hz := uintptr(pinnedPollMS)
	if hidden {
		hz = 1000
	} else if down >= 0 || scene.run || math.Abs(scene.Pets[0].VY)+math.Abs(scene.Pets[1].VY)+math.Abs(scene.Pets[0].VX)+math.Abs(scene.Pets[1].VX) > 2 {
		hz = 35
		if scene.Saving {
			hz = 50
		}
		if scene.Reduced {
			hz = 100
		}
	} else if !cardUp && hot < 0 {
		hz = quietPollMS
	}
	park := false
	autoPark := false
	reducedPark := false
	pinnedPark := false
	if hz == quietPollMS && !sampled && canParkRest() {
		if scene.quietParkable() {
			hz = quietVitalsMS(time.Now(), lastVitals, vit.CPU)
			park = hz > quietPollMS
		} else if !menuOpen && scene.autoplayRestParkable() {
			hz = min(quietVitalsMS(time.Now(), lastVitals, vit.CPU), autoplayRestMS(scene.cooldown))
			park = hz > quietPollMS
			autoPark = park
		}
	} else if hz == pinnedPollMS && !sampled && canParkPinnedRest() {
		deadline := pinnedVitalsMS(time.Now(), lastVitals, vit.CPU)
		if scene.quietParkable() && deadline > pinnedPollMS {
			hz = deadline
			park = true
			pinnedPark = true
		} else if scene.autoplayRestParkable() {
			// The old coalescer retains its >250ms admission bound and
			// the last ordinary model tick before the next animation.
			sleep := min(deadline, autoplayRestMS(scene.cooldown))
			if sleep > quietPollMS {
				hz = sleep
				park = true
				pinnedPark = true
				autoPark = true
			}
		}
	} else if hz == 100 && !sampled && canParkRest() && !menuOpen && scene.reducedBeatParkable() {
		// Keep the existing vitals deadline; short deadlines use the
		// original reduced-motion timer, not the 250 ms rest fallback.
		limit := quietVitalsMS(time.Now(), lastVitals, vit.CPU) / 100 * 100
		sleep := min(limit, reducedBeatDelayMS(scene.left))
		if sleep > quietPollMS {
			hz = sleep
			park = true
			reducedPark = true
		}
	}
	if rate != hz {
		if quietParked || park {
			// Preserve the known prior timer on a failed rearm, with an
			// ordinary fallback. External wakes can then safely retry.
			if call(u, "SetTimer", ctl, 1, hz, 0) == 0 {
				fallback := uintptr(quietPollMS)
				if reducedPark {
					fallback = 100
				} else if pinnedPark {
					fallback = pinnedPollMS
				}
				if hz != fallback && call(u, "SetTimer", ctl, 1, fallback, 0) != 0 {
					rate = fallback
					quietParked = false
				}
				return
			}
		} else {
			call(u, "SetTimer", ctl, 1, hz, 0)
		}
		rate = hz
	}
	quietParked = park
	if autoPark {
		autoRestMS = hz
		autoRestCooldown = scene.cooldown
	}
	if reducedPark {
		reducedBeatMS = hz
		reducedBeatLeft = scene.left
	}
}
func dragMove(i int, p point) {
	if down != i {
		return
	}
	dx, dy := p.X-holdStart.X, p.Y-holdStart.Y
	if !drag && math.Hypot(float64(dx), float64(dy)) < float64(dim(3)) {
		return
	}
	drag = true
	if !single {
		setAnchor(anchor.X+dx, anchor.Y+dy, p)
	} else {
		a := &scene.Pets[i]
		a.X = clip(initialX+float64(dx)/scale, 0, stageW-64)
		a.Y = clip(initialY-float64(dy)/scale, 0, stageH-56)
		now := time.Now()
		delta := now.Sub(sampleT).Seconds()
		if delta > 0 {
			speedX = clip(float64(p.X-lastPtr.X)/scale/delta, -260, 260)
			speedY = clip(-float64(p.Y-lastPtr.Y)/scale/delta, -280, 280)
		}
		lastPtr = p
		sampleT = now
	}
	place()
}
func endDrag(i int, click bool) {
	if down != i {
		return
	}
	down = -1
	scene.Held = -1
	call(u, "ReleaseCapture")
	if drag {
		if single && !scene.Reduced {
			if time.Since(sampleT) > 80*time.Millisecond {
				speedX, speedY = 0, 0
			}
			scene.Pets[i].VX = speedX
			scene.Pets[i].VY = speedY
		}
		save()
	} else if click {
		scene.nextSolo(i)
	}
	drag = false
	hot = -1
	tick()
}
func track(h uintptr) {
	a := struct {
		Size, Flags uint32
		H           uintptr
		Hover       uint32
	}{}
	a.Size = uint32(unsafe.Sizeof(a))
	a.Flags = 2
	a.H = h
	call(u, "TrackMouseEvent", ptr(&a))
}
func recoverInput() {
	// Resume/lock rebase the simulation clock as before; do not accumulate
	// elapsed time while Windows was suspended.
	autoRestMS = 0
	autoRestCooldown = 0
	reducedBeatMS = 0
	reducedBeatLeft = 0
	if down >= 0 {
		endDrag(down, false)
	}
	hot = -1
	leaveAt = time.Time{}
	pinned = false
	closeCard()
	oldStamp = time.Time{}
	if suspended {
		tick()
		return
	}
	lastTick = time.Now()
	sample()
	oldRects = [2]rect{}
	place()
	tick()
}
func initTray() {
	n := notify{Window: ctl, ID: 1, Flags: 7, Callback: 0x8021, Icon: icon}
	n.Size = uint32(unsafe.Sizeof(n))
	copy(n.Tip[:], syscall.StringToUTF16("Pixel Duet"))
	call(shell, "Shell_NotifyIconW", 0, ptr(&n))
}
func removeTray() {
	n := notify{Window: ctl, ID: 1}
	n.Size = uint32(unsafe.Sizeof(n))
	call(shell, "Shell_NotifyIconW", 2, ptr(&n))
}
func askMenu(i int) {
	wasMenuOpen := menuOpen
	menuOpen = true
	if autoRestMS != 0 || reducedBeatMS != 0 || (quietParked && pinned && cardUp) {
		tick()
	}
	if down >= 0 {
		endDrag(down, false)
	}
	if !pinned {
		closeCard()
	}
	hot = -1
	m := call(u, "CreatePopupMenu")
	defer call(u, "DestroyMenu", m)
	appendItem(m, 1, lang("PC vitals", "电脑状态"), pinned)
	appendItem(m, 2, lang("Play together", "双宠联动"), false)
	sep(m)
	names := [2]string{lang("Orange pet", "橙色小宠"), lang("Purple cat", "紫色猫猫")}
	for j, name := range names {
		group := sub(m, name)
		for n, id := range lib.Poses {
			appendItem(group, 1000+j*100+n, id, false)
		}
	}
	duos := sub(m, lang("Duets", "联动舞台"))
	for n, s := range lib.Scores {
		appendItem(duos, 1300+n, s.Name, false)
	}
	looks := sub(m, lang("Wardrobe", "衣橱"))
	for j, name := range names {
		q := sub(looks, name)
		for n, l := range lib.Labels {
			ix := 0
			if zh() {
				ix = 1
			}
			appendItem(q, 1500+j*100+n, l[j][ix], pref.Outfits[j] == n)
		}
	}
	act := sub(m, lang("Activity", "活跃度"))
	for n, id := range []string{lang("Balanced", "均衡"), lang("Quiet", "安静"), lang("Playful", "活泼")} {
		appendItem(act, 20+n, id, scene.Behavior == n)
	}
	sep(m)
	appendItem(m, 3, lang("Hide pets", "隐藏小宠"), hidden)
	appendItem(m, 4, lang("Move to this display", "移到当前显示器"), false)
	appendItem(m, 5, lang("Reduce motion", "减弱动态效果"), scene.Reduced)
	if sysReduce {
		call(u, "EnableMenuItem", m, 5, 1)
	}
	appendItem(m, 6, lang("Check for updates…", "检查更新…"), false)
	appendItem(m, 7, lang("Check weekly", "每周检查更新"), pref.Automatic)
	sep(m)
	appendItem(m, 9, lang("Quit Pixel Duet", "退出 Pixel Duet"), false)
	p := cursor()
	call(u, "SetForegroundWindow", ctl)
	id := int(call(u, "TrackPopupMenu", m, 0x100|0x2, uintptr(p.X), uintptr(p.Y), 0, ctl, 0))
	call(u, "PostMessageW", ctl, 0, 0, 0)
	if hidden && (id == 1 || id == 2 || (id >= 1000 && id < 1200) || (id >= 1300 && id < 1300+len(lib.Scores))) {
		hidden = false
		oldRects = [2]rect{}
		place()
	}
	switch {
	case id == 1:
		pinned = !pinned
		if pinned {
			showCard(i)
		} else {
			closeCard()
		}
	case id == 2:
		scene.nextDuo()
	case id == 3:
		hidden = !hidden
		if hidden {
			hide(pets[0])
			hide(pets[1])
			closeCard()
			pinned = false
		}
		oldRects = [2]rect{}
	case id == 4:
		home()
		hidden = false
		oldRects = [2]rect{}
	case id == 5:
		manualReduce = !manualReduce
		systemMotion()
		scene.rest()
	case id == 6:
		startUpdate(true)
	case id == 7:
		pref.Automatic = !pref.Automatic
		scheduleUpdates()
	case id == 9:
		call(u, "PostQuitMessage", 0)
	case id >= 20 && id <= 22:
		scene.Behavior = id - 20
		scene.rest()
	case id >= 1000 && id < 1200:
		scene.solo((id-1000)/100, (id-1000)%100)
	case id >= 1300 && id < 1300+len(lib.Scores):
		scene.start(lib.Scores[id-1300].Beats)
	case id >= 1500 && id < 1700:
		pref.Outfits[(id-1500)/100] = (id - 1500) % 100
	}
	save()
	menuOpen = wasMenuOpen
	tick()
}
func proc(h uintptr, m uint32, w, l uintptr) uintptr {
	if h == 0 {
		return 0
	}
	i := -1
	if h == pets[0] {
		i = 0
	} else if h == pets[1] {
		i = 1
	}
	switch m {
	case 0x318: // WM_PRINTCLIENT: render the app surface into the requested device context.
		if w != 0 && (i >= 0 || h == card) {
			drawContent(h, w, i)
			return 0
		}
	case 0x000f:
		if i >= 0 || h == card {
			paintWindow(h, i)
			return 0
		}
	case 0x14:
		return 1
	case 0x21:
		return 3
	case 0x200:
		if i >= 0 {
			if down == i {
				dragMove(i, cursor())
			} else {
				if hot != i {
					hot = i
					hoverSince = time.Now()
					leaveAt = time.Time{}
				}
				track(h)
				// A pinned card neither follows this hover nor closes on
				// leave. Avoid waking a stationary epoch for every mouse
				// move, while actual down, drag, menu and display still wake.
				if !(quietParked && canParkPinnedRest() && (scene.quietParkable() || scene.autoplayRestParkable())) {
					wakeQuietTimer()
				}
			}
		} else if h == card {
			leaveAt = time.Time{}
			track(h)
		}
		return 0
	case 0x2a3:
		if i >= 0 && hot == i {
			hot = -1
		}
		if i >= 0 || h == card {
			leaveAt = time.Now().Add(230 * time.Millisecond)
		}
		return 0
	case 0x201:
		if i >= 0 {
			if !pinned {
				closeCard()
			}
			holdStart = cursor()
			anchor = point{ox, oy}
			single = call(u, "GetKeyState", 0x12)&0x8000 != 0
			drag = false
			down = i
			initialX = scene.Pets[i].X
			initialY = scene.Pets[i].Y
			speedX = 0
			speedY = 0
			sampleT = time.Now()
			lastPtr = holdStart
			scene.rest()
			scene.Held = i
			call(u, "SetCapture", h)
			wakeQuietTimer()
		}
		return 0
	case 0x202:
		if i >= 0 {
			endDrag(i, true)
		}
		return 0
	case 0x215, 0x1f:
		if i >= 0 {
			endDrag(i, false)
		}
		return 0
	case 0x205:
		if i >= 0 {
			askMenu(i)
		}
		return 0
	case 0x02b1: // WTS_SESSION_LOCK / UNLOCK: drop transient capture, not preferences.
		if h == ctl && (w == 7 || w == 8) {
			if w == 7 {
				settleReducedBeat(time.Now())
			}
			suspended = w == 7
			recoverInput()
		}
		return 0
	case 0x0218: // PBT_APMRESUMESUSPEND / PBT_APMRESUMEAUTOMATIC.
		if h == ctl && (w == 4 || w == 7 || w == 18) {
			if w == 4 {
				settleReducedBeat(time.Now())
			}
			suspended = w == 4
			recoverInput()
		}
		return 1
	case 0x0113:
		if h == ctl && w == 2 && pref.Automatic {
			weeklyUpdate()
			return 0
		}
		if h == ctl && w == 1 {
			tick()
		}
		return 0
	case 0x8021:
		if l == 0x205 || l == 0x202 || l == 0x7b {
			askMenu(0)
		}
		return 0
	case 0x8022:
		finishUpdate()
		return 0
	case 0x1a, 0x7e, 0x2e0:
		if ctl != 0 {
			now := time.Now()
			settleAutoplayRest(now)
			settleReducedBeat(now)
			systemMotion()
			if card != 0 {
				refreshCardMaterial()
			}
			p := point{ox + dim(stageW/2), oy + dim(stageH/2)}
			setAnchor(ox, oy, p)
			oldRects = [2]rect{}
			wakeQuietTimer()
		}
		return 0
	case 0x10:
		if h == ctl {
			call(u, "PostQuitMessage", 0)
		}
		return 0
	}
	if uintptr(m) == taskbar && h == ctl {
		initTray()
		return 0
	}
	return call(u, "DefWindowProcW", h, uintptr(m), w, l)
}
func main() {
	runtime.LockOSThread()
	if handleCommand() {
		return
	}
	mut, _, status := k.NewProc("CreateMutexW").Call(0, 1, uintptr(unsafe.Pointer(ws("Local\\PixelDuet.Windows.Desktop"))))
	if mut == 0 {
		return
	}
	defer call(k, "CloseHandle", mut)
	if status == syscall.Errno(183) {
		return
	}
	cls := ws("PixelDuet.Win32.Desktop")
	if u.NewProc("SetProcessDpiAwarenessContext").Find() == nil {
		call(u, "SetProcessDpiAwarenessContext", ^uintptr(3))
	}
	loadPrefs()
	systemMotion()
	home()
	if pref.Position {
		setAnchor(pref.X, pref.Y, point{pref.X + 90, pref.Y + 60})
	}
	inst = call(k, "GetModuleHandleW", 0)
	icon = petIcon()
	cr := wc{Size: uint32(unsafe.Sizeof(wc{})), Proc: syscall.NewCallback(proc), Instance: inst, Icon: icon, SmallIcon: icon, Cursor: call(u, "LoadCursorW", 0, 32512), Name: cls}
	if call(u, "RegisterClassExW", ptr(&cr)) == 0 {
		panic("RegisterClassEx")
	}
	create := func(name string, extra uintptr) uintptr {
		return call(u, "CreateWindowExW", ex|extra, ptr(cls), txt(name), styles, 0, 0, 0, 0, 0, 0, inst, 0)
	}
	ctl = create("PixelDuet.Controller", 0)
	for i, n := range []string{"Pixel Duet · Orange", "Pixel Duet · Cat"} {
		pets[i] = create(n, 0x80000)
		call(u, "SetLayeredWindowAttributes", pets[i], 0xff00ff, 255, 1)
	}
	card = create("Pixel Duet • PC vitals", 0x80000)
	refreshCardMaterial()
	if ctl == 0 || pets[0] == 0 || pets[1] == 0 || card == 0 {
		panic("CreateWindowEx")
	}
	taskbar = call(u, "RegisterWindowMessageW", txt("TaskbarCreated"))
	initTray()
	if call(wts, "WTSRegisterSessionNotification", ctl, 0) != 0 {
		defer call(wts, "WTSUnRegisterSessionNotification", ctl)
	}
	defer removeTray()
	sample()
	place()
	tick()
	scheduleUpdates()
	if len(os.Args) == 2 && os.Args[1] == "--show-stats" {
		pinned = true
		showCard(0)
		wakeQuietTimer()
	}
	var q msg
	for {
		v := int32(call(u, "GetMessageW", ptr(&q), 0, 0, 0))
		if v <= 0 {
			break
		}
		call(u, "TranslateMessage", ptr(&q))
		call(u, "DispatchMessageW", ptr(&q))
	}
	save()
}
