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
	Phase string
	AtMS float64
	Message uint32
	Window, WParam uintptr
	Rate uintptr
	VitalsStamp int64
	VitalsCPU float64
	Down, Hot, Pose, Frame, Step, SoloNext, PoseOne, FrameOne, Behavior int
	Cooldown float64
	Card, Pinned, Running, Suspended bool
	Left, Y, VY float64
}

// Native WM_TIMER is approximate. A stopwatch is the authority for the
// fixture's exact prospective minimum; the sentinel only wakes the pump.
func watchdogRemainingMS(duration, elapsed time.Duration) uintptr {
	remaining:=duration-elapsed
	if remaining<=0 {return 0}
	ms:=uintptr((remaining+time.Millisecond-1)/time.Millisecond)
	if ms<10 {ms=10} // Win32 USER_TIMER_MINIMUM
	return ms
}

func TestQuietNativeProof(t *testing.T) {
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
	summary := map[string]any{"mode": mode, "pid": os.Getpid(), "schema": "pixelduet-actual-win32-autoplay-rest-proof-v1"}
	self,err:=os.Executable()
	if err!=nil {t.Fatal(err)}
	selfBytes,err:=os.ReadFile(self)
	if err!=nil {t.Fatal(err)}
	selfHash:=sha256.Sum256(selfBytes)
	summary["executable"]=self
	summary["executableSHA256"]=hex.EncodeToString(selfHash[:])
	summary["executableBytes"]=len(selfBytes)
	completed := false
	var cls *uint16
	var owned []uintptr
	// Raw events must survive a failing assertion, not just a green path.
	defer func() {
		// Failure during the owned down phase must not retain capture.
		captured:=call(u,"GetCapture")
		for _,h:=range owned {
			if captured!=0 && captured==h {
				down=-1;scene.Held=-1;drag=false
				call(u,"ReleaseCapture")
				break
			}
		}
		call(u, "KillTimer", ctl, 1)
		call(u, "KillTimer", ctl, 77)
		for n:=len(owned)-1; n>=0; n-- { call(u, "DestroyWindow", owned[n]) }
		remaining:=0
		for _,h:=range owned { if call(u,"IsWindow",h)!=0 {remaining++} }
		if cls != nil {call(u,"UnregisterClassW",ptr(cls),inst)}
		summary["windowsRemaining"]=remaining
		summary["watchdogEarlyRearms"]=watchdogEarlyRearms
		summary["complete"]=completed && !t.Failed() && remaining==0
		summary["events"]=events
		data,err:=json.MarshalIndent(summary,"","  ")
		if err!=nil {t.Error(err);return}
		f,err:=os.OpenFile(output,os.O_WRONLY|os.O_CREATE|os.O_EXCL,0600)
		if err!=nil {t.Error(err);return}
		_,err=f.Write(append(data,byte(10))); closeErr:=f.Close()
		if err!=nil || closeErr!=nil {t.Errorf("raw evidence %v/%v",err,closeErr)}
		if remaining!=0 {t.Error("owned window cleanup incomplete")}
	}()
	record:=func(h uintptr,m uint32,w uintptr) {
		events=append(events,quietEvent{
			Phase:phase, AtMS:float64(time.Since(start))/float64(time.Millisecond),Message:m,Window:h,WParam:w,
			Rate:rate,VitalsStamp:lastVitals.UnixNano(),VitalsCPU:vit.CPU,Down:down,Hot:hot,
			Pose:scene.Pets[0].Pose,Frame:scene.Pets[0].Frame,Step:scene.tick,SoloNext:scene.SoloNext[0],Card:cardUp,
			Pinned:pinned,Running:scene.run,Suspended:suspended,Left:scene.left,Y:scene.Pets[0].Y,VY:scene.Pets[0].VY,
			PoseOne:scene.Pets[1].Pose,FrameOne:scene.Pets[1].Frame,Behavior:scene.Behavior,Cooldown:scene.cooldown,
		})
	}
	wnd:=syscall.NewCallback(func(h uintptr,m uint32,w,l uintptr) uintptr {
		if h==ctl && ctl!=0 && m==0x113 && w==77 {return 0}
		res:=proc(h,m,w,l)
		switch m {
		case 0x113:
			if h==ctl && w==1 {record(h,m,w)}
		case 0x200,0x2a3,0x201,0x202,0x215,0x7e,0x2b1,0x218,0x000f:
			if h==ctl || h==pets[0] || h==pets[1] || h==card {record(h,m,w)}
		}
		return res
	})
	must:=func(ok bool,why string) {if !ok {t.Fatal(why)}}
	pump:=func(duration time.Duration) time.Duration {
		// One actual low-priority deadline sentinel on the owned controller;
		// no polling, timer resolution, scheduler, clock or global input changes.
		began:=time.Now()
		ms:=watchdogRemainingMS(duration,0)
		if call(u,"SetTimer",ctl,77,ms,0)==0 {t.Fatal("actual proof deadline timer")}
		for {
			var q msg
			n:=int32(call(u,"GetMessageW",ptr(&q),0,0,0))
			if n<=0 {t.Fatal("actual GetMessage ended unexpectedly")}
			if q.H==ctl && q.M==0x113 && q.W==77 {
				if remaining:=watchdogRemainingMS(duration,time.Since(began));remaining!=0 {
					// Re-arm only the task-owned deadline sentinel. Never
					// relax the native elapsed lower/upper bound.
					if call(u,"SetTimer",ctl,77,remaining,0)==0 {t.Fatal("actual early deadline rearm")}
					watchdogEarlyRearms++
					continue
				}
				call(u,"KillTimer",ctl,77)
				break
			}
			call(u,"TranslateMessage",ptr(&q))
			call(u,"DispatchMessageW",ptr(&q))
		}
		return time.Since(began)
	}
	phaseCount:=func(s string) int {
		n:=0;for _,r:=range events {if r.Phase==s && r.Message==0x113 && r.Window==ctl && r.WParam==1 {n++}}
		return n
	}
	getRect:=func(h uintptr) rect {
		var r rect
		must(call(u,"GetWindowRect",h,ptr(&r))!=0,"owned real window bounds")
		return r
	}
	post:=func(h uintptr,m uint32,w,l uintptr) {
		must(call(u,"PostMessageW",h,uintptr(m),w,l)!=0,"post to exact owned native window")
	}
	send:=func(h uintptr,m uint32,w,l uintptr) {call(u,"SendMessageW",h,uintptr(m),w,l)}
	under:=func() uintptr {return call(u,"WindowFromPoint",pack(cursor()))}

	// Replay the observed V2 early native sentinel and exact/late boundaries
	// in actual Go before creating any test windows. These are QA controls.
	watchdogCases:=[]uintptr{
		watchdogRemainingMS(15*time.Second,14989680200*time.Nanosecond),
		watchdogRemainingMS(15*time.Second,14999999999*time.Nanosecond),
		watchdogRemainingMS(15*time.Second,15*time.Second),
		watchdogRemainingMS(15*time.Second,15001*time.Millisecond),
	}
	must(watchdogCases[0]==11 && watchdogCases[1]==10 && watchdogCases[2]==0 && watchdogCases[3]==0,"prospective monotonic deadline controls")
	summary["watchdogRemainingControlsMS"]=watchdogCases

	if u.NewProc("SetProcessDpiAwarenessContext").Find()==nil {call(u,"SetProcessDpiAwarenessContext",^uintptr(3))}
	// Same actual window class callback and layered setup as main; no tray,
	// startup/update installer, real preference file, or session mutation.
	scene=NewScene()
	pref=settings{Behavior:1}
	scene.Behavior=1
	manualReduce=true
	systemMotion()
	inst=call(k,"GetModuleHandleW",0)
	cls=ws("PixelDuet.QuietProof."+strconv.Itoa(os.Getpid()))
	cr:=wc{Size:uint32(unsafe.Sizeof(wc{})),Proc:wnd,Instance:inst,Cursor:call(u,"LoadCursorW",0,32512),Name:cls}
	must(call(u,"RegisterClassExW",ptr(&cr))!=0,"owned class registration")
	create:=func(name string,extra uintptr) uintptr {
		h:=call(u,"CreateWindowExW",ex|extra,ptr(cls),txt(name),styles,0,0,0,0,0,0,inst,0)
		must(h!=0,"owned real Win32 window")
		owned=append(owned,h)
		var owner uint32
		must(call(u,"GetWindowThreadProcessId",h,ptr(&owner))!=0 && int(owner)==os.Getpid(),"exact HWND/PID binding")
		return h
	}
	ctl=create("PixelDuet.QA.Quiet.Controller",0)
	for i,n:=range []string{"PixelDuet.QA.Quiet.Orange","PixelDuet.QA.Quiet.Cat"} {
		pets[i]=create(n,0x80000)
		must(call(u,"SetLayeredWindowAttributes",pets[i],0xff00ff,255,1)!=0,"layered key admission")
	}
	card=create("PixelDuet.QA.Quiet.Card",0x80000)
	refreshCardMaterial()
	summary["ownedWindows"]=owned
	summary["actualSystemReduced"]=sysReduce
	p0:=cursor(); fg0:=call(u,"GetForegroundWindow")
	summary["cursorBefore"]=p0
	summary["foregroundBefore"]=fg0
	moveAway:=func() {
		p:=cursor(); area,s:=monitor(p);scale=s
		corners:=[]point{{area.L+20,area.T+20},{area.R-dim(stageW)-20,area.T+20},{area.L+20,area.B-dim(stageH)-20},{area.R-dim(stageW)-20,area.B-dim(stageH)-20}}
		for _,xy:=range corners {
			setAnchor(xy.X,xy.Y,p);place()
			if cardUp {alignCard(activeCardPet)}
			h:=under()
			if h!=pets[0] && h!=pets[1] && h!=card {return}
		}
		t.Fatal("native pointer-away placement inadmissible")
	}
	moveAway()
	// Real two-read native vitals sample warmup; never dummy accounting values.
	oldStamp=time.Time{}
	sample()
	pump(200*time.Millisecond)
	sample()
	must(vit.CPU>=0 && vit.Mem>=0 && vit.Total>0,"native actual warm vitals")
	hot=-1
	leaveAt=time.Time{}
	must(scene.Pets[0].Y==0 && scene.Pets[1].Y==0 && !scene.run,"actual static fixture")
	lastTick=time.Now()
	tick()
	phase="quiet"
	qBefore:=lastVitals
	qrate:=rate
	quietElapsed:=pump(15*time.Second)
	qAfter:=lastVitals
	qn:=phaseCount("quiet")
	for _,ev:=range events {if ev.Phase=="quiet" && ev.Message!=0x113 && ev.Message!=0x000f {t.Fatal("uncontrolled input/display during quiet fixture")}}
	summary["quiet"]=map[string]any{"initialRate":qrate,"actualWakeCount":qn,"elapsedMS":float64(quietElapsed)/float64(time.Millisecond),"lastVitalsDeltaMS":float64(qAfter.Sub(qBefore))/float64(time.Millisecond),"firstVitalsStamp":qBefore.UnixNano(),"lastVitalsStamp":qAfter.UnixNano(),"finalRate":rate,"cpu":vit.CPU}
	must(quietElapsed>=15*time.Second && quietElapsed<16500*time.Millisecond,"native quiet deadline elapsed outside admission")
	must(qAfter.Sub(qBefore)>12*time.Second && qAfter.Sub(qBefore)<=13*time.Second && vit.CPU>=0,"actual vitals not maintained at old deadline")
	must(!cardUp && hot<0 && down<0 && !scene.run && scene.Pets[0].Y==0 && scene.Pets[1].Y==0,"actual quiet state changed")
	must(keys[0]==pref.Outfits[0]*len(lib.Poses)+scene.Pets[0].Pose && shown[0]==scene.Pets[0].Frame,"quiet vitals paint caught up")
	// A and B both contain the previously independently accepted quiet
	// patch. Its actual behavior is a required no-regression control.
	must(qrate>250 && qn>=1 && qn<=4,"previous actual quiet deadline callback count")

	// Move only our own windows under the unchanged real pointer. Verify actual
	// HWND hit admission on an opaque sprite pixel before the native mouse event.
	phase="hover-preflight"
	hoverP:=cursor()
	var pixels [4*W*H]byte
	must(cycle(0,pref.Outfits[0],scene.Pets[0].Pose,pixels[:])==nil,"actual current embedded sprite")
	// Center-first; an opaque fallback is deterministic, never modify the cursor.
	hit:=false
	for _,px:=range []point{{16,14},{16,16},{12,14},{20,14},{16,18},{12,18},{20,18},{16,10},{12,10},{20,10}} {
		if pixels[scene.Pets[0].Frame*W*H+int(px.Y)*W+int(px.X)]==0 {continue}
		_,s:=monitor(hoverP);scale=s
		setAnchor(hoverP.X-dim(scene.Pets[0].X)-dim(float64(2*px.X+1)),hoverP.Y-dim(stageH-56-scene.Pets[0].Y)-dim(float64(2*px.Y+1)),hoverP)
		place()
		if under()==pets[0] {hit=true;break}
	}
	must(hit && !cardUp && cursor()==hoverP,"actual owned opaque pointer hit")
	phase="hover"
	hoverStart:=float64(time.Since(start))/float64(time.Millisecond)
	post(pets[0],0x200,0,0)
	pump(900*time.Millisecond)
	firstOpen:=-1.
	for _,x:=range events {if x.Phase=="hover" && x.Card {firstOpen=x.AtMS-hoverStart;break}}
	summary["hover"]=map[string]any{"card":cardUp,"firstOpenMS":firstOpen,"startMS":hoverStart,"actualOpaqueHit":hit,"nativeHitAfter":under()==pets[0],"pet":activeCardPet,"rate":rate}
	must(cardUp && !pinned && activeCardPet==0 && firstOpen>=350-25 && firstOpen<=900,"actual hover card not opened in existing response envelope")
	phase="leave"
	moveAway()
	post(pets[0],0x2a3,0,0)
	pump(800*time.Millisecond)
	must(!cardUp && hot<0 && under()!=pets[0] && under()!=pets[1],"actual transient card did not close")
	summary["leave"]=map[string]any{"closed":!cardUp,"rate":rate}

	// Exact product callback down/up to our HWND only, no system mouse input.
	phase="click"
	before:=scene.SoloNext[0]
	send(pets[0],0x201,1,0)
	must(down==0 && scene.Held==0,"actual owned down not applied")
	pump(120*time.Millisecond)
	send(pets[0],0x202,0,0)
	must(down<0 && scene.Held<0 && scene.run && scene.Pets[0].Pose==before && scene.SoloNext[0]==(before+13)%len(lib.Poses),"owned click selection and immediate scene transition")
	firstLeft:=scene.left
	pump(220*time.Millisecond)
	must(keys[0]==pref.Outfits[0]*len(lib.Poses)+scene.Pets[0].Pose && shown[0]==scene.Pets[0].Frame && rate<=100 && scene.run,"native click paint/state lost")
	pump(1900*time.Millisecond)
	must(!scene.run && down<0 && !cardUp,"actual click cycle failed to settle")
	summary["click"]=map[string]any{"expected":before,"advanced":scene.SoloNext[0],"firstLeftSeconds":firstLeft,"settled":!scene.run,"rate":rate}

	// Display-change event on our controller only (no system mode/DPI change).
	phase="display"
	from:=getRect(pets[0])
	window(pets[0],from.L+8,from.T+8,from.R-from.L,from.B-from.T)
	must(getRect(pets[0]).L!=from.L,"real displaced test HWND")
	post(ctl,0x7e,0,0)
	pump(500*time.Millisecond)
	actual:=getRect(pets[0]);want:=oldRects[0]
	must(actual.L==want.L && actual.T==want.T && actual.R-actual.L==want.R && actual.B-actual.T==want.B,"actual display handler failed to place")
	summary["display"]=map[string]any{"actual":actual,"expectedStage":want}

	// Scoped synthetic WTS notifications to the dedicated controller only.
	phase="suspend-enter"
	post(ctl,0x2b1,7,0)
	pump(300*time.Millisecond)
	must(suspended && rate==0,"owner session lock did not stop timer")
	phase="suspended"
	pump(550*time.Millisecond)
	must(phaseCount("suspended")==0,"real timer woke in suspended state")
	phase="resume"
	post(ctl,0x2b1,8,0)
	pump(1350*time.Millisecond)
	must(!suspended && rate>0 && vit.CPU>=0,"owner session resume/vitals lost")
	summary["suspend"]=map[string]any{"suspendedWakes":phaseCount("suspended"),"resumed":!suspended,"resumeRate":rate}

	// Default Balanced and Playful actual Win32 timer delivery. Both A/B
	// start with the same ordinary rest() state and original deterministic
	// sequence. Only the local model policy is controlled; no global change.
	autoRuns:=make(map[string]any)
	for _, profile:=range []struct{name string; behavior int; due time.Duration}{
		{"balanced",0,7*time.Second},
		{"playful",2,4*time.Second},
	}{
		phase="auto-setup"
		scene=NewScene()
		scene.Behavior=profile.behavior
		scene.Reduced=false
		scene.Saving=false
		scene.Condition=0
		scene.rest()
		due:=float64(profile.due)/float64(time.Millisecond)
		moveAway()
		sample()
		scene.Saving=false // controlled local non-saving motion, not OS change
		scene.rest()
		h:=scene.Condition
		must(!scene.run && scene.cooldown==profile.due.Seconds() && scene.tick==0 && !scene.Reduced && scene.Pets[0].VX==0 && scene.Pets[1].VX==0,"same actual default rest fixture")
		lastTick=time.Now()
		tick()
		phase="auto-"+profile.name
		origin:=float64(time.Since(start))/float64(time.Millisecond)
		initialRate:=rate
		pump(profile.due+800*time.Millisecond)
		first:=-1.
		waiting:=0
		var started quietEvent
		paintOne:=false
		for _,r:=range events {
			if r.Phase!=phase {continue}
			if r.Message==0x113 && r.Window==ctl && r.WParam==1 {
				if first<0 && r.Step==0 {waiting++}
				if first<0 && r.Step>0 {first=r.AtMS-origin;started=r}
			}
			if r.Message==0x000f && r.Window==pets[1] && r.Step==1 {paintOne=true}
		}
		autoRuns[profile.name]=map[string]any{"dueMS":due,"startMS":origin,"firstStartMS":first,"waitingCallbacks":waiting,"initialRate":initialRate,"step":started.Step,"pose":started.PoseOne,"expectedPose":pose("nod"),"actualPaintOne":paintOne,"sameCondition":scene.Condition==h,"finalStep":scene.tick}
		must(first>=due-100 && first<=due+650 && started.Step==1 && started.PoseOne==pose("nod") && started.Running && scene.tick==1 && scene.run && scene.Condition==h,"actual autoplay deadline/identity")
		must(keys[1]==pref.Outfits[1]*len(lib.Poses)+scene.Pets[1].Pose && shown[1]==scene.Pets[1].Frame && paintOne,"actual autoplay frame reached owned window")
		if mode=="A" {must(initialRate==250 && waiting>=int(due/250)-4,"old normal resting callback count")} else {must(initialRate>250 && waiting>=1 && waiting<=4,"new normal resting callback count")}
	}
	summary["autoRest"]=autoRuns

	// An actual click while default autoplay is sleeping must reset/rearm
	// the original next action immediately, not inherit the dormant time.
	phase="auto-gesture-setup"
	scene=NewScene()
	scene.Behavior=0
	scene.Reduced=false
	scene.Saving=false
	scene.rest()
	moveAway()
	sample()
	scene.Saving=false
	scene.rest()
	lastTick=time.Now()
	tick()
	gestureRate:=rate
	pump(1000*time.Millisecond)
	must(scene.tick==0 && !scene.run,"uninterrupted autoplay started too soon")
	phase="auto-gesture"
	gesturePose:=scene.SoloNext[0]
	send(pets[0],0x201,1,0)
	must(down==0 && scene.Held==0,"normal resting owner press not applied")
	immediateDownRate:=rate
	if mode=="B" {must(immediateDownRate<=100,"new parked default timer did not immediately wake")}
	pump(300*time.Millisecond)
	must(down==0 && scene.Held==0 && rate<=100,"normal resting timer did not wake by the existing next callback")
	send(pets[0],0x202,0,0)
	must(scene.tick==0 && scene.run && scene.Pets[0].Pose==gesturePose && scene.left>1.25,"dormant time incorrectly advanced new manually requested action")
	gestureLeft:=scene.left
	pump(1900*time.Millisecond)
	must(scene.tick==0 && !scene.run && down<0,"manual action/normal cooldown did not settle")
	summary["autoGesture"]=map[string]any{"initialRate":gestureRate,"immediateDownRate":immediateDownRate,"expectedPose":gesturePose,"firstLeftSeconds":gestureLeft,"step":scene.tick,"settled":!scene.run}

	// Explicit controlled local model policy, not a change of system motion
	// settings. An ambient cooldown and physical velocities must stay awake.
	phase="autoplay"
	scene.Reduced=false;scene.Saving=false;scene.Behavior=0;scene.cooldown=.03
	beforeTick:=scene.tick
	tick()
	pump(550*time.Millisecond)
	must(scene.tick>beforeTick,"actual enabled autoplay cooldown was parked")
	summary["autoplay"]=map[string]any{"oldTick":beforeTick,"newTick":scene.tick,"rate":rate,"controlledLocalPolicy":true}
	phase="airborne"
	scene.rest();scene.Reduced=false;scene.Saving=false;scene.Behavior=1
	scene.Pets[0].Y=0;scene.Pets[0].VY=155;scene.Pets[0].VX=0
	lastTick=time.Now()
	tick()
	pump(80*time.Millisecond)
	must(scene.Pets[0].Y>0 && rate<=50 && !math.IsNaN(scene.Pets[0].Y),"actual physical rise was parked")
	summary["airborne"]=map[string]any{"actualY":scene.Pets[0].Y,"rate":rate,"controlledLocalPolicy":true}

	summary["cursorAfter"]=cursor()
	summary["foregroundAfter"]=call(u,"GetForegroundWindow")
	must(cursor()==p0 && call(u,"GetForegroundWindow")==fg0,"unexpected global cursor or foreground change")
	completed=true
}
