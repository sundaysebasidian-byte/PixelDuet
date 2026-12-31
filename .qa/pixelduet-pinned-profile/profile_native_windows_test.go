// QA only. Actual product HWND callbacks and Go runtime attribution;
// not linked into either release binary, never sends global input.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"runtime"
	"runtime/debug"
	"runtime/pprof"
	"strconv"
	"syscall"
	"testing"
	"time"
	"unsafe"
)

type profileRow struct {
	Phase                                  string
	MS                                     float64
	Message                                uint32
	Window, Param, Rate                    uintptr
	Sample                                 int64
	Card, Pinned, Running, Reduced, Saving bool
	Step, Down, Pose, Frame                int
	Cooldown, Left, VY                     float64
}
type procMemory struct {
	Size, Faults                                                              uint32
	PeakWS, WS, PeakPool, Pool, PeakNonpage, Nonpage, Page, PeakPage, Private uintptr
}

func runtimeSnapshot() map[string]any {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	var p procMemory
	p.Size = uint32(unsafe.Sizeof(p))
	h := call(k, "GetCurrentProcess")
	ok := call(k, "K32GetProcessMemoryInfo", h, ptr(&p), uintptr(p.Size))
	if ok == 0 {
		panic("native process memory counters unavailable")
	}
	n, _ := runtime.ThreadCreateProfile(nil)
	return map[string]any{
		"privateBytes": p.Private, "workingSetBytes": p.WS, "heapAlloc": m.HeapAlloc, "heapSys": m.HeapSys,
		"heapIdle": m.HeapIdle, "heapInuse": m.HeapInuse, "heapReleased": m.HeapReleased,
		"stackSys": m.StackSys, "mspanSys": m.MSpanSys, "mcacheSys": m.MCacheSys,
		"gcSys": m.GCSys, "otherSys": m.OtherSys, "buckHashSys": m.BuckHashSys, "sys": m.Sys,
		"totalAlloc": m.TotalAlloc, "numGC": m.NumGC, "pauseNs": m.PauseTotalNs,
		"procs": runtime.GOMAXPROCS(0), "cpuCount": runtime.NumCPU(), "goroutines": runtime.NumGoroutine(), "createdThreads": n,
	}
}
func profileDeadline(duration, elapsed time.Duration) uintptr {
	remain := duration - elapsed
	if remain <= 0 {
		return 0
	}
	return max(uintptr(10), uintptr((remain+time.Millisecond-1)/time.Millisecond))
}
func TestPinnedProfileNative(t *testing.T) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	label := os.Getenv("PIXELDUET_PROFILE_LABEL")
	out := os.Getenv("PIXELDUET_PROFILE_OUT")
	if (label != "A" && label != "B") || out == "" {
		t.Fatal("exact isolated proof env")
	}
	start := time.Now()
	phase := "setup"
	events := make([]profileRow, 0, 4096)
	report := map[string]any{"schema": "pixelduet-pinned-actual-native-profile-v1", "label": label, "pid": os.Getpid(), "runtimeInitial": runtimeSnapshot()}
	var owned []uintptr
	var cls *uint16
	complete := false
	must := func(v bool, s string) {
		if !v {
			t.Fatal(s)
		}
	}
	var profile *os.File
	profiling := false
	defer func() {
		if profiling {
			pprof.StopCPUProfile()
		}
		if profile != nil {
			_ = profile.Close()
		}
		captured := call(u, "GetCapture")
		for _, h := range owned {
			if captured == h && h != 0 {
				down = -1
				scene.Held = -1
				drag = false
				call(u, "ReleaseCapture")
				break
			}
		}
		if ctl != 0 {
			call(u, "KillTimer", ctl, 1)
			call(u, "KillTimer", ctl, 77)
		}
		for i := len(owned) - 1; i >= 0; i-- {
			call(u, "DestroyWindow", owned[i])
		}
		remaining := 0
		for _, h := range owned {
			if call(u, "IsWindow", h) != 0 {
				remaining++
			}
		}
		if cls != nil {
			call(u, "UnregisterClassW", ptr(cls), inst)
		}
		report["events"] = events
		report["remaining"] = remaining
		report["complete"] = complete && !t.Failed() && remaining == 0
		b, err := json.MarshalIndent(report, "", "  ")
		if err != nil {
			t.Error(err)
			return
		}
		f, err := os.OpenFile(out, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			t.Error(err)
			return
		}
		_, err = f.Write(append(b, byte(10)))
		ce := f.Close()
		if err != nil || ce != nil {
			t.Errorf("evidence write %v %v", err, ce)
		}
		if remaining != 0 {
			t.Error("owned windows retained")
		}
	}()
	elapsed := func() float64 { return float64(time.Since(start)) / float64(time.Millisecond) }
	record := func(h uintptr, m uint32, w uintptr) {
		events = append(events, profileRow{Phase: phase, MS: elapsed(), Message: m, Window: h, Param: w, Rate: rate, Sample: lastVitals.UnixNano(), Card: cardUp, Pinned: pinned, Running: scene.run, Reduced: scene.Reduced, Saving: scene.Saving, Step: scene.tick, Down: down, Pose: scene.Pets[0].Pose, Frame: scene.Pets[0].Frame, Cooldown: scene.cooldown, Left: scene.left, VY: scene.Pets[0].VY})
	}
	wnd := syscall.NewCallback(func(h uintptr, m uint32, w, l uintptr) uintptr {
		if h == ctl && ctl != 0 && m == 0x113 && w == 77 {
			return 0
		}
		ret := proc(h, m, w, l)
		if h == ctl && m == 0x113 && w == 1 || (h == pets[0] || h == pets[1] || h == card) && h != 0 && (m == 0xf || m == 0x200 || m == 0x201 || m == 0x202) {
			record(h, m, w)
		}
		return ret
	})
	pump := func(d time.Duration) time.Duration {
		begin := time.Now()
		ms := profileDeadline(d, 0)
		must(call(u, "SetTimer", ctl, 77, ms, 0) != 0, "owned deadline timer")
		for {
			var q msg
			n := int32(call(u, "GetMessageW", ptr(&q), 0, 0, 0))
			must(n > 0, "owned GetMessage")
			if q.H == ctl && q.M == 0x113 && q.W == 77 {
				left := profileDeadline(d, time.Since(begin))
				if left != 0 {
					must(call(u, "SetTimer", ctl, 77, left, 0) != 0, "early deadline rearm")
					continue
				}
				call(u, "KillTimer", ctl, 77)
				break
			}
			call(u, "TranslateMessage", ptr(&q))
			call(u, "DispatchMessageW", ptr(&q))
		}
		return time.Since(begin)
	}
	send := func(h uintptr, m uint32, w, l uintptr) { call(u, "SendMessageW", h, uintptr(m), w, l) }
	count := func(p string, m uint32, h uintptr) int {
		n := 0
		for _, r := range events {
			if r.Phase == p && r.Message == m && r.Window == h {
				n++
			}
		}
		return n
	}
	if u.NewProc("SetProcessDpiAwarenessContext").Find() == nil {
		call(u, "SetProcessDpiAwarenessContext", ^uintptr(3))
	}
	scene = NewScene()
	pref = settings{Behavior: 1}
	scene.Behavior = 1
	manualReduce = true
	systemMotion()
	report["actualSystemReduced"] = sysReduce
	inst = call(k, "GetModuleHandleW", 0)
	cls = ws("PixelDuet.Profile." + strconv.Itoa(os.Getpid()))
	cr := wc{Size: uint32(unsafe.Sizeof(wc{})), Proc: wnd, Instance: inst, Cursor: call(u, "LoadCursorW", 0, 32512), Name: cls}
	must(call(u, "RegisterClassExW", ptr(&cr)) != 0, "owned class")
	create := func(name string, extra uintptr) uintptr {
		h := call(u, "CreateWindowExW", ex|extra, ptr(cls), txt(name), styles, 0, 0, 0, 0, 0, 0, inst, 0)
		must(h != 0, "owned hwnd")
		owned = append(owned, h)
		var id uint32
		must(call(u, "GetWindowThreadProcessId", h, ptr(&id)) != 0 && int(id) == os.Getpid(), "actual hwnd process")
		return h
	}
	ctl = create("Profile.Controller", 0)
	pets[0] = create("Profile.Orange", 0x80000)
	pets[1] = create("Profile.Cat", 0x80000)
	card = create("Profile.Card", 0x80000)
	for _, h := range pets {
		must(call(u, "SetLayeredWindowAttributes", h, 0xff00ff, 255, 1) != 0, "layer key")
	}
	refreshCardMaterial()
	report["owned"] = owned
	p0, fg0 := cursor(), call(u, "GetForegroundWindow")
	report["cursorBefore"] = p0
	report["foregroundBefore"] = fg0
	area, sc := monitor(p0)
	scale = sc
	away := false
	for _, p := range []point{{area.L + 20, area.T + 20}, {area.R - dim(stageW) - 20, area.T + 20}, {area.L + 20, area.B - dim(stageH) - 20}, {area.R - dim(stageW) - 20, area.B - dim(stageH) - 20}} {
		setAnchor(p.X, p.Y, p0)
		place()
		h := call(u, "WindowFromPoint", pack(p0))
		if h != pets[0] && h != pets[1] {
			away = true
			break
		}
	}
	must(away, "owned pointer-away stage")
	oldStamp = time.Time{}
	sample()
	pump(250 * time.Millisecond)
	sample()
	must(vit.CPU >= 0 && vit.Total > 0, "native actual vitals")
	pinned = true
	showCard(0)
	hot = -1
	leaveAt = time.Time{}
	scene.rest()
	lastTick = time.Now()
	tick()
	must(cardUp && pinned && scene.quietParkable(), "pinned static real card")
	report["runtimeWarm"] = runtimeSnapshot()
	report["initialPinnedRate"] = rate
	phase = "pinned-static"
	before := lastVitals.UnixNano()
	duration := pump(20 * time.Second)
	samples := []int64{before}
	for _, r := range events {
		if r.Phase == phase && r.Message == 0x113 && r.Window == ctl && r.Sample != samples[len(samples)-1] {
			samples = append(samples, r.Sample)
		}
	}
	maxGap := int64(0)
	for i := 1; i < len(samples); i++ {
		maxGap = max(maxGap, samples[i]-samples[i-1])
	}
	callbacks := count(phase, 0x113, ctl)
	paints := count(phase, 0xf, card)
	must(duration >= 20*time.Second && duration < 22*time.Second && len(samples) >= 8 && maxGap <= int64(2500*time.Millisecond) && paints >= 7 && cardUp && pinned && !scene.run, "actual pinned card stayed visible and sampled")
	if label == "A" {
		must(callbacks >= 80, "old actual pinned periodic callbacks")
	} else {
		must(callbacks >= 10 && callbacks <= 35, "new actual pinned deadline callbacks")
	}
	report["static"] = map[string]any{"elapsedMS": float64(duration) / float64(time.Millisecond), "callbacks": callbacks, "cardPaints": paints, "samples": samples, "maxGapNS": maxGap}
	phase = "pinned-hover"
	oldTick := lastTick
	oldRate := rate
	for n := 0; n < 32; n++ {
		send(pets[0], 0x200, 0, 0)
	}
	must(cardUp && pinned && lastTick == oldTick && rate == oldRate, "pinned no transient hover wake")
	report["hoverNoWake"] = true

	// Real post-click source path, not physical global input. The old pinned
	// timer may rearm on its next regular 160ms callback; B wakes immediately.
	phase = "pinned-press"
	expected := scene.SoloNext[0]
	send(pets[0], 0x201, 1, 0)
	must(down == 0 && scene.Held == 0, "actual pinned press")
	if label == "B" {
		must(rate <= 100, "new actual pinned press immediate re-arm")
	}
	pump(250 * time.Millisecond)
	must(down == 0 && rate <= 100, "both actual pressed cadence")
	send(pets[0], 0x202, 0, 0)
	must(down < 0 && scene.Held < 0 && scene.run && scene.Pets[0].Pose == expected, "actual pinned release selected exact pose")
	pump(2100 * time.Millisecond)
	must(!scene.run && cardUp && pinned, "actual pinned reduced action settles")
	report["press"] = map[string]any{"actualPose": expected, "settled": true, "cardRetained": true, "actualDownUp": true}

	// Normal-mode QA path only: do not change the Windows global animation policy.
	// Force the scene's existing non-reduced branch to exercise native physics/
	// paints even when the disposable runner's OS accessibility policy is reduced.
	phase = "pinned-autoplay"
	scene.Reduced = false
	scene.Saving = false
	scene.Behavior = 0
	scene.rest()
	scene.cooldown = 3.5
	scene.tick = 0
	hot = -1
	lastTick = time.Now()
	tick()
	must(scene.autoplayRestParkable(), "actual selected normal stationary autoplay state")
	origin := elapsed()
	pump(4500 * time.Millisecond)
	first := -1.
	wakes := 0
	for _, r := range events {
		if r.Phase == phase && r.Message == 0x113 && r.Window == ctl && r.MS >= origin && first < 0 {
			wakes++
			if r.Step > 0 && r.Running {
				first = r.MS - origin
			}
		}
	}
	must(first >= 3150 && first <= 4100 && scene.tick == 1, "actual first autoplay within original final-tick boundary")
	if label == "A" {
		must(wakes >= 15, "old card autoplay periodic cadence")
	} else {
		must(wakes <= 12, "new card autoplay parked cadence")
	}
	report["auto"] = map[string]any{"originMS": origin, "firstActionMS": first, "callbacksUntilAction": wakes, "step": scene.tick, "normalScenePolicyQAOnly": true}
	scene.Behavior = 1
	scene.rest()
	pinned = false
	closeCard()
	hot = -1
	lastTick = time.Now()
	tick()
	report["runtimeAfterPinned"] = runtimeSnapshot()

	// Source-bound CPU stack attribution during ordinary animation, not a
	// timing contest; capture both variants with same actual native action count.
	phase = "ordinary-profile"
	profilePath := os.Getenv("PIXELDUET_PROFILE_CPU")
	must(profilePath != "", "owned profile path")
	var err error
	profile, err = os.OpenFile(profilePath, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	must(err == nil, "fresh CPU profile")
	must(pprof.StartCPUProfile(profile) == nil, "actual CPU profile")
	profiling = true
	scene.Reduced = false
	scene.Saving = false
	scene.Behavior = 1
	var selected []int
	for n := 0; n < 20; n++ {
		expected := scene.SoloNext[n%2]
		send(pets[n%2], 0x201, 1, 0)
		send(pets[n%2], 0x202, 0, 0)
		must(scene.run && scene.Pets[n%2].Pose == expected, "actual exact ordinary action")
		selected = append(selected, expected)
		pump(2100 * time.Millisecond)
		must(!scene.run, "ordinary action returned to rest")
	}
	pprof.StopCPUProfile()
	profiling = false
	must(profile.Close() == nil, "capture CPU profile")
	profile = nil
	report["ordinary"] = map[string]any{"actualActions": selected, "petPaints": count(phase, 0xf, pets[0]) + count(phase, 0xf, pets[1]), "normalScenePolicyQAOnly": true}
	report["runtimeAfterOrdinary"] = runtimeSnapshot()
	// Diagnostic only: runtime scavenger and scheduler reduction are NOT
	// shipping mutations. Attribute potentially reclaimable Go memory.
	phase = "diagnostic-reclaim"
	debug.FreeOSMemory()
	pump(2 * time.Second)
	report["runtimeAfterScavenge"] = runtimeSnapshot()
	if runtime.GOMAXPROCS(0) > 2 {
		runtime.GOMAXPROCS(2)
		debug.FreeOSMemory()
		pump(2 * time.Second)
		report["runtimeAfterScheduler2"] = runtimeSnapshot()
	}
	must(cursor() == p0 && call(u, "GetForegroundWindow") == fg0, "no actual global cursor/focus interference")
	report["cursorAfter"] = cursor()
	report["foregroundAfter"] = call(u, "GetForegroundWindow")
	report["privateDiagnosticOnly"] = true
	complete = true
	fmt.Printf("ACTUAL_PINNED_PROFILE label=%s static=%d samples=%d auto=%v ordinary=%d\n", label, callbacks, len(samples), first, len(selected))
}
