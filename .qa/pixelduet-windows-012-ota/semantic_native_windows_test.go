// QA-only: this identical test fixture is materialized into both actual
// Windows source trees. It never appears in either production binary.
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"math"
	"os"
	"runtime"
	"strconv"
	"syscall"
	"testing"
	"time"
	"unsafe"
)

type quietEvent struct {
	Phase                                                               string
	AtMS                                                                float64
	Message                                                             uint32
	Window, WParam                                                      uintptr
	Rate                                                                uintptr
	VitalsStamp                                                         int64
	VitalsCPU                                                           float64
	Down, Hot, Pose, Frame, Step, SoloNext, SoloNextOne, PoseOne, FrameOne, Behavior int
	Cooldown                                                            float64
	Card, Pinned, Running, Suspended, Reduced                           bool
	Left, Y, VY                                                         float64
}

// Native WM_TIMER is approximate. A stopwatch is the authority for the
// fixture's exact prospective minimum; the sentinel only wakes the pump.
func watchdogRemainingMS(duration, elapsed time.Duration) uintptr {
	remaining := duration - elapsed
	if remaining <= 0 {
		return 0
	}
	ms := uintptr((remaining + time.Millisecond - 1) / time.Millisecond)
	if ms < 10 {
		ms = 10
	} // Win32 USER_TIMER_MINIMUM
	return ms
}

func TestReducedBeatNativeProof(t *testing.T) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	mode := os.Getenv("PIXELDUET_QUIET_PROOF")
	output := os.Getenv("PIXELDUET_QUIET_EVIDENCE")
	if (mode != "A" && mode != "B") || output == "" {
		t.Fatal("prospective owned native fixture mode/evidence required")
	}
	start := time.Now()
	phase := "setup"
	var events []quietEvent
	var watchdogEarlyRearms int
	summary := map[string]any{"mode": mode, "pid": os.Getpid(), "schema": "pixelduet-actual-win32-reduced-beat-proof-v1"}
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	selfBytes, err := os.ReadFile(self)
	if err != nil {
		t.Fatal(err)
	}
	selfHash := sha256.Sum256(selfBytes)
	summary["executable"] = self
	summary["executableSHA256"] = hex.EncodeToString(selfHash[:])
	summary["executableBytes"] = len(selfBytes)
	completed := false
	var cls *uint16
	var owned []uintptr
	// Raw events must survive a failing assertion, not just a green path.
	defer func() {
		// Failure during the owned down phase must not retain capture.
		captured := call(u, "GetCapture")
		for _, h := range owned {
			if captured != 0 && captured == h {
				down = -1
				scene.Held = -1
				drag = false
				call(u, "ReleaseCapture")
				break
			}
		}
		call(u, "KillTimer", ctl, 1)
		call(u, "KillTimer", ctl, 77)
		for n := len(owned) - 1; n >= 0; n-- {
			call(u, "DestroyWindow", owned[n])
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
		summary["windowsRemaining"] = remaining
		summary["watchdogEarlyRearms"] = watchdogEarlyRearms
		summary["complete"] = completed && !t.Failed() && remaining == 0
		summary["events"] = events
		data, err := json.MarshalIndent(summary, "", "  ")
		if err != nil {
			t.Error(err)
			return
		}
		f, err := os.OpenFile(output, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			t.Error(err)
			return
		}
		_, err = f.Write(append(data, byte(10)))
		closeErr := f.Close()
		if err != nil || closeErr != nil {
			t.Errorf("raw evidence %v/%v", err, closeErr)
		}
		if remaining != 0 {
			t.Error("owned window cleanup incomplete")
		}
	}()
	record := func(h uintptr, m uint32, w uintptr) {
		events = append(events, quietEvent{
			Phase: phase, AtMS: float64(time.Since(start)) / float64(time.Millisecond), Message: m, Window: h, WParam: w,
			Rate: rate, VitalsStamp: lastVitals.UnixNano(), VitalsCPU: vit.CPU, Down: down, Hot: hot,
			Pose: scene.Pets[0].Pose, Frame: scene.Pets[0].Frame, Step: scene.tick, SoloNext: scene.SoloNext[0], Card: cardUp,
			Pinned: pinned, Running: scene.run, Suspended: suspended, Reduced: scene.Reduced, Left: scene.left, Y: scene.Pets[0].Y, VY: scene.Pets[0].VY,
			SoloNextOne: scene.SoloNext[1], PoseOne: scene.Pets[1].Pose, FrameOne: scene.Pets[1].Frame, Behavior: scene.Behavior, Cooldown: scene.cooldown,
		})
	}
	wnd := syscall.NewCallback(func(h uintptr, m uint32, w, l uintptr) uintptr {
		if h == ctl && ctl != 0 && m == 0x113 && w == 77 {
			return 0
		}
		res := proc(h, m, w, l)
		switch m {
		case 0x113:
			if h == ctl && w == 1 {
				record(h, m, w)
			}
		case 0x200, 0x2a3, 0x201, 0x202, 0x215, 0x7e, 0x2b1, 0x218, 0x000f:
			if h == ctl || h == pets[0] || h == pets[1] || h == card {
				record(h, m, w)
			}
		}
		return res
	})
	must := func(ok bool, why string) {
		if !ok {
			t.Fatal(why)
		}
	}
	pump := func(duration time.Duration) time.Duration {
		// One actual low-priority deadline sentinel on the owned controller;
		// no polling, timer resolution, scheduler, clock or global input changes.
		began := time.Now()
		ms := watchdogRemainingMS(duration, 0)
		if call(u, "SetTimer", ctl, 77, ms, 0) == 0 {
			t.Fatal("actual proof deadline timer")
		}
		for {
			var q msg
			n := int32(call(u, "GetMessageW", ptr(&q), 0, 0, 0))
			if n <= 0 {
				t.Fatal("actual GetMessage ended unexpectedly")
			}
			if q.H == ctl && q.M == 0x113 && q.W == 77 {
				if remaining := watchdogRemainingMS(duration, time.Since(began)); remaining != 0 {
					// Re-arm only the task-owned deadline sentinel. Never
					// relax the native elapsed lower/upper bound.
					if call(u, "SetTimer", ctl, 77, remaining, 0) == 0 {
						t.Fatal("actual early deadline rearm")
					}
					watchdogEarlyRearms++
					continue
				}
				call(u, "KillTimer", ctl, 77)
				break
			}
			call(u, "TranslateMessage", ptr(&q))
			call(u, "DispatchMessageW", ptr(&q))
		}
		return time.Since(began)
	}
	phaseCount := func(s string) int {
		n := 0
		for _, r := range events {
			if r.Phase == s && r.Message == 0x113 && r.Window == ctl && r.WParam == 1 {
				n++
			}
		}
		return n
	}
	getRect := func(h uintptr) rect {
		var r rect
		must(call(u, "GetWindowRect", h, ptr(&r)) != 0, "owned real window bounds")
		return r
	}
	post := func(h uintptr, m uint32, w, l uintptr) {
		must(call(u, "PostMessageW", h, uintptr(m), w, l) != 0, "post to exact owned native window")
	}
	send := func(h uintptr, m uint32, w, l uintptr) { call(u, "SendMessageW", h, uintptr(m), w, l) }
	under := func() uintptr { return call(u, "WindowFromPoint", pack(cursor())) }

	// Replay the observed V2 early native sentinel and exact/late boundaries
	// in actual Go before creating any test windows. These are QA controls.
	watchdogCases := []uintptr{
		watchdogRemainingMS(15*time.Second, 14989680200*time.Nanosecond),
		watchdogRemainingMS(15*time.Second, 14999999999*time.Nanosecond),
		watchdogRemainingMS(15*time.Second, 15*time.Second),
		watchdogRemainingMS(15*time.Second, 15001*time.Millisecond),
	}
	must(watchdogCases[0] == 11 && watchdogCases[1] == 10 && watchdogCases[2] == 0 && watchdogCases[3] == 0, "prospective monotonic deadline controls")
	summary["watchdogRemainingControlsMS"] = watchdogCases

	if u.NewProc("SetProcessDpiAwarenessContext").Find() == nil {
		call(u, "SetProcessDpiAwarenessContext", ^uintptr(3))
	}
	// Same actual window class callback and layered setup as main; no tray,
	// startup/update installer, real preference file, or session mutation.
	scene = NewScene()
	pref = settings{Behavior: 1}
	scene.Behavior = 1
	manualReduce = true
	systemMotion()
	inst = call(k, "GetModuleHandleW", 0)
	cls = ws("PixelDuet.QuietProof." + strconv.Itoa(os.Getpid()))
	cr := wc{Size: uint32(unsafe.Sizeof(wc{})), Proc: wnd, Instance: inst, Cursor: call(u, "LoadCursorW", 0, 32512), Name: cls}
	must(call(u, "RegisterClassExW", ptr(&cr)) != 0, "owned class registration")
	create := func(name string, extra uintptr) uintptr {
		h := call(u, "CreateWindowExW", ex|extra, ptr(cls), txt(name), styles, 0, 0, 0, 0, 0, 0, inst, 0)
		must(h != 0, "owned real Win32 window")
		owned = append(owned, h)
		var owner uint32
		must(call(u, "GetWindowThreadProcessId", h, ptr(&owner)) != 0 && int(owner) == os.Getpid(), "exact HWND/PID binding")
		return h
	}
	ctl = create("PixelDuet.QA.Quiet.Controller", 0)
	for i, n := range []string{"PixelDuet.QA.Quiet.Orange", "PixelDuet.QA.Quiet.Cat"} {
		pets[i] = create(n, 0x80000)
		must(call(u, "SetLayeredWindowAttributes", pets[i], 0xff00ff, 255, 1) != 0, "layered key admission")
	}
	card = create("PixelDuet.QA.Quiet.Card", 0x80000)
	refreshCardMaterial()
	summary["ownedWindows"] = owned
	summary["actualSystemReduced"] = sysReduce
	p0 := cursor()
	fg0 := call(u, "GetForegroundWindow")
	summary["cursorBefore"] = p0
	summary["foregroundBefore"] = fg0
	moveAway := func() {
		p := cursor()
		area, s := monitor(p)
		scale = s
		corners := []point{{area.L + 20, area.T + 20}, {area.R - dim(stageW) - 20, area.T + 20}, {area.L + 20, area.B - dim(stageH) - 20}, {area.R - dim(stageW) - 20, area.B - dim(stageH) - 20}}
		for _, xy := range corners {
			setAnchor(xy.X, xy.Y, p)
			place()
			if cardUp {
				alignCard(activeCardPet)
			}
			h := under()
			if h != pets[0] && h != pets[1] && h != card {
				return
			}
		}
		t.Fatal("native pointer-away placement inadmissible")
	}
	moveAway()
	// Real two-read native vitals sample warmup; never dummy accounting values.
	oldStamp = time.Time{}
	sample()
	pump(200 * time.Millisecond)
	sample()
	must(vit.CPU >= 0 && vit.Mem >= 0 && vit.Total > 0, "native actual warm vitals")
	hot = -1
	leaveAt = time.Time{}
	must(scene.Pets[0].Y == 0 && scene.Pets[1].Y == 0 && !scene.run, "actual static fixture")
	lastTick = time.Now()
	tick()
	phase = "quiet-control"
	qrate := rate
	pump(600 * time.Millisecond)
	must(qrate > 250 && phaseCount("quiet-control") == 0 && !scene.run, "already accepted resting timer must stay parked")
	summary["quietControl"] = map[string]any{"rate": qrate, "callbacks": phaseCount("quiet-control")}

	elapsedMS := func() float64 { return float64(time.Since(start)) / float64(time.Millisecond) }
	actualClick := func(pet int) int {
		expected := scene.SoloNext[pet]
		send(pets[pet], 0x201, 1, 0)
		must(down == pet && scene.Held == pet, "actual product down")
		pump(120 * time.Millisecond)
		must(down == pet && rate <= 100, "actual ordinary press timing")
		send(pets[pet], 0x202, 0, 0)
		must(scene.run && down < 0 && scene.Held < 0 && scene.Pets[pet].Pose == expected && scene.SoloNext[pet] == (expected+13)%len(lib.Poses), "actual click selection and immediate state")
		must(keys[pet] == pref.Outfits[pet]*len(lib.Poses)+expected && shown[pet] == scene.Pets[pet].Frame, "actual paint selection state")
		return expected
	}
	// Start actual reduced solo through owned Win32 down/up, then measure
	// actual WM_TIMER deliveries until native product leaves the beat.
	phase = "solo-setup"
	moveAway()
	scene.rest()
	scene.Reduced = true
	before := actualClick(0)
	origin := elapsedMS()
	initialLeft := scene.left
	initialRate := rate
	must(scene.Reduced && scene.Pets[0].Frame == 0 && initialLeft > 1.25 && initialLeft <= 1.5, "actual stationary reduced click")
	phase = "solo"
	pump(2000 * time.Millisecond)
	restAt := -1.
	wakes := 0
	paint := false
	for _, r := range events {
		if (r.Phase == "solo-setup" || r.Phase == "solo") && r.Message == 0x000f && r.Window == pets[0] && r.Pose == before && r.Frame == 0 {
			paint = true
		}
		if r.Phase != "solo" || r.Message != 0x113 || r.WParam != 1 || r.Window != ctl || restAt >= 0 {
			continue
		}
		wakes++
		if !r.Running {
			restAt = r.AtMS - origin
		}
	}
	must(!scene.run && restAt >= initialLeft*1000-75 && restAt <= initialLeft*1000+300 && paint, "actual reduced pose painted and returned at existing deadline")
	if mode == "A" {
		must(initialRate == 100 && wakes >= 9 && wakes <= 19, "old actual static beat callbacks")
	} else {
		must(initialRate > 250 && wakes >= 2 && wakes <= 6, "new actual static beat callback count")
	}
	summary["solo"] = map[string]any{"expectedPose": before, "startMS": origin, "initialLeftSeconds": initialLeft, "initialRate": initialRate, "callbacksUntilRest": wakes, "firstRestMS": restAt, "actualPaint": paint, "settled": !scene.run}

	// A second click during a previously armed beat must cancel and re-arm
	// immediately, without applying old elapsed countdown to the new beat.
	phase = "interrupt-first"
	firstPose := actualClick(0)
	firstRate := rate
	pump(300 * time.Millisecond)
	must(scene.run && scene.Pets[0].Pose == firstPose, "actual interrupt precondition")
	phase = "interrupt-second"
	nextPose := scene.SoloNext[0]
	send(pets[0], 0x201, 1, 0)
	immediateDownRate := rate
	must(down == 0 && scene.Held == 0 && !scene.run && immediateDownRate <= 100, "previous beat canceled and actual press rearmed")
	pump(120 * time.Millisecond)
	send(pets[0], 0x202, 0, 0)
	secondLeft := scene.left
	must(scene.run && scene.Pets[0].Pose == nextPose && scene.SoloNext[0] == (nextPose+13)%len(lib.Poses) && secondLeft > 1.25, "old dormant time advanced replacement beat")
	pump(1900 * time.Millisecond)
	must(!scene.run && down < 0, "actual interrupted replacement settled")
	summary["interrupt"] = map[string]any{"firstPose": firstPose, "firstRate": firstRate, "secondPose": nextPose, "immediateDownRate": immediateDownRate, "secondLeftSeconds": secondLeft, "settled": true}

	// Original complete three-beat Quiet applause score from the exact
	// source catalog, no artificial beats or truncation.
	phase = "duet-setup"
	scene.rest()
	scene.Reduced = true
	var chosen *Score
	for j := range lib.Scores {
		if lib.Scores[j].Name == "Quiet applause" {
			chosen = &lib.Scores[j]
			break
		}
	}
	must(chosen != nil && len(chosen.Beats) == 3, "real source complete score fixture")
	wantSeconds := []float64{.8, .72, .86}
	wantPoses := [][2]int{{22, 27}, {35, 20}, {29, 13}}
	for j, b := range chosen.Beats {
		must(b.Seconds == wantSeconds[j] && [2]int{b.Pets[0].Pose, b.Pets[1].Pose} == wantPoses[j], "exact original source score")
	}
	scene.start(chosen.Beats)
	lastTick = time.Now()
	tick()
	duetStart := elapsedMS()
	firstLeft := scene.left
	duetRate := rate
	phase = "duet"
	pump(3400 * time.Millisecond)
	type boundary struct {
		Beat       int
		AtMS, Left float64
		Poses      [2]int
	}
	boundaries := []boundary{{0, 0, firstLeft, wantPoses[0]}}
	paints := [3][2]bool{}
	count := 0
	for _, r := range events {
		if (r.Phase == "duet" || r.Phase == "duet-setup") && r.Message == 0x000f && r.Running && r.Reduced && r.Frame == 0 && r.FrameOne == 0 {
			pair := [2]int{r.Pose, r.PoseOne}
			for j, want := range wantPoses {
				if pair == want {
					if r.Window == pets[0] {
						paints[j][0] = true
					}
					if r.Window == pets[1] {
						paints[j][1] = true
					}
				}
			}
		}
		if r.Phase != "duet" || r.Message != 0x113 || r.WParam != 1 || r.Window != ctl || len(boundaries) == 4 {
			continue
		}
		count++
		last := boundaries[len(boundaries)-1]
		if !r.Running {
			must(last.Beat == 2, "actual source duet skipped a beat")
			boundaries = append(boundaries, boundary{3, r.AtMS - duetStart, 0, [2]int{r.Pose, r.PoseOne}})
		} else if pair := ([2]int{r.Pose, r.PoseOne}); pair != last.Poses {
			idx := last.Beat + 1
			must(idx < 3 && pair == wantPoses[idx], "actual source duet order")
			boundaries = append(boundaries, boundary{idx, r.AtMS - duetStart, r.Left, pair})
		}
	}
	must(!scene.run && len(boundaries) == 4, "actual complete source duet")
	for j := 0; j < 3; j++ {
		dur := boundaries[j+1].AtMS - boundaries[j].AtMS
		must(dur >= boundaries[j].Left*1000-75 && dur <= boundaries[j].Left*1000+300 && paints[j][0] && paints[j][1], "actual duet deadline and both paint events")
	}
	summary["duet"] = map[string]any{"score": chosen.Name, "seconds": wantSeconds, "initialRate": duetRate, "startMS": duetStart, "boundaries": boundaries, "callbacksUntilRest": count, "actualPaints": paints, "settled": true}

	// Native hover while a reduced beat is parked; reposition our actual
	// opaque window under the unchanged pointer, then deliver the product
	// WM_MOUSEMOVE and verify the existing card deadline.
	phase = "hover-setup"
	scene = NewScene()
	scene.Reduced = true
	scene.Behavior = 1
	moveAway()
	lastTick = time.Now()
	tick()
	hoverPose := actualClick(0)
	hoverParkRate := rate
	pump(180 * time.Millisecond)
	hoverP := cursor()
	var pixels [4 * W * H]byte
	must(cycle(0, pref.Outfits[0], scene.Pets[0].Pose, pixels[:]) == nil, "source current sprite")
	hit := false
	for _, px := range []point{{16, 14}, {16, 16}, {12, 14}, {20, 14}, {16, 18}, {12, 18}, {20, 18}, {16, 10}, {12, 10}, {20, 10}} {
		if pixels[scene.Pets[0].Frame*W*H+int(px.Y)*W+int(px.X)] == 0 {
			continue
		}
		_, s := monitor(hoverP)
		scale = s
		setAnchor(hoverP.X-dim(scene.Pets[0].X)-dim(float64(2*px.X+1)), hoverP.Y-dim(stageH-56-scene.Pets[0].Y)-dim(float64(2*px.Y+1)), hoverP)
		place()
		if under() == pets[0] {
			hit = true
			break
		}
	}
	must(hit && cursor() == hoverP && !cardUp && scene.run, "actual native pointer hit during active reduced pose")
	phase = "hover"
	hoverStart := elapsedMS()
	post(pets[0], 0x200, 0, 0)
	pump(900 * time.Millisecond)
	firstOpen := -1.
	for _, r := range events {
		if r.Phase == "hover" && r.Card && firstOpen < 0 {
			firstOpen = r.AtMS - hoverStart
		}
	}
	must(cardUp && firstOpen >= 325 && firstOpen <= 900 && activeCardPet == 0, "actual hover wake existing envelope")
	summary["hover"] = map[string]any{"pose": hoverPose, "initialRate": hoverParkRate, "actualHit": hit, "firstOpenMS": firstOpen, "card": cardUp}
	phase = "leave"
	moveAway()
	post(pets[0], 0x2a3, 0, 0)
	pump(850 * time.Millisecond)
	must(!cardUp && hot < 0 && !scene.run, "actual hover close and beat settle")
	summary["leave"] = map[string]any{"closed": true, "settled": true}

	// Display notification only to own controller, while reduced static
	// beat is active. Displaced actual owned window must snap back.
	phase = "display-setup"
	displayPose := actualClick(0)
	pump(180 * time.Millisecond)
	r := getRect(pets[0])
	window(pets[0], r.L+8, r.T+8, r.R-r.L, r.B-r.T)
	must(getRect(pets[0]).L != r.L, "actual displaced owned window")
	phase = "display"
	post(ctl, 0x7e, 0, 0)
	pump(250 * time.Millisecond)
	actual := getRect(pets[0])
	want := oldRects[0]
	must(actual.L == want.L && actual.T == want.T && actual.R-actual.L == want.R && actual.B-actual.T == want.B && scene.run && scene.Pets[0].Pose == displayPose, "actual display wakes and preserves beat")
	pump(1500 * time.Millisecond)
	must(!scene.run, "actual display beat settled")
	summary["display"] = map[string]any{"actual": actual, "expected": want, "pose": displayPose, "settled": true}

	// Session lock/unlock delivered only to the owned controller.
	phase = "suspend-setup"
	suspendPose := actualClick(0)
	pump(200 * time.Millisecond)
	post(ctl, 0x2b1, 7, 0)
	pump(250 * time.Millisecond)
	must(suspended && rate == 0, "actual owner suspend stops reduced timer")
	phase = "suspended"
	pump(500 * time.Millisecond)
	must(phaseCount("suspended") == 0, "actual suspended owner timer woke")
	phase = "resume"
	post(ctl, 0x2b1, 8, 0)
	pump(2100 * time.Millisecond)
	must(!suspended && !scene.run && rate > 0, "actual owner resume and reduced beat settled")
	summary["suspend"] = map[string]any{"pose": suspendPose, "suspendedWakes": phaseCount("suspended"), "resumed": true, "settled": true}

	// Exact local non-reduced animation control. No system/API setting
	// change; scene model alone uses original normal-motion policy.
	phase = "normal-setup"
	scene = NewScene()
	scene.Reduced = false
	scene.Saving = false
	scene.Behavior = 1
	moveAway()
	lastTick = time.Now()
	scene.solo(0, pose("jump"))
	tick()
	phase = "normal"
	pump(180 * time.Millisecond)
	animated := false
	for _, r := range events {
		if r.Phase == "normal" && r.Message == 0x113 && !r.Reduced && r.Frame > 0 && r.Y > 0 && !math.IsNaN(r.Y) && r.Rate <= 50 {
			animated = true
		}
	}
	must(animated && scene.run && rate <= 50, "normal-motion physical action was parked")
	pump(2000 * time.Millisecond)
	must(!scene.run, "normal-motion action settled")
	summary["normal"] = map[string]any{"actualAnimatedAndAirborne": animated, "settled": !scene.run, "controlledLocalPolicy": true}
	// Actual per-click state witness, separately from the shipping executable's
	// 64 clicked pixel frames. The two nod frame-0 poses are art-identical to
	// idle under reduced motion; capture actual dispatch, not a synthetic model.
	scene = NewScene()
	scene.Reduced, scene.Behavior = true, 1
	moveAway()
	lastTick = time.Now()
	tick()
	semantic := make([]map[string]any, 0, 64)
	for slot := 0; slot < 64; slot++ {
		pet := slot % 2
		expected := (13 + 13*(slot/2)) % len(lib.Poses)
		must(scene.SoloNext[pet] == expected, "actual ordered click prestate")
		phase = "semantic-" + strconv.Itoa(100+slot)[1:]
		actual := actualClick(pet)
		must(actual == expected && scene.Pets[pet].Frame == 0 && scene.Reduced, "actual ordered reduced frame-0 dispatch")
		semantic = append(semantic, map[string]any{"slot":slot, "pet":pet, "beforeNext":expected, "afterNext":scene.SoloNext[pet], "actualPose":scene.Pets[pet].Pose, "frame":scene.Pets[pet].Frame, "HWND":pets[pet], "PID":os.Getpid(), "reduced":scene.Reduced})
	}
	summary["solosSemantic"] = semantic
	summary["cursorAfter"] = cursor()
	summary["foregroundAfter"] = call(u, "GetForegroundWindow")
	must(cursor() == p0 && call(u, "GetForegroundWindow") == fg0, "unexpected global cursor or foreground change")
	completed = true
}
