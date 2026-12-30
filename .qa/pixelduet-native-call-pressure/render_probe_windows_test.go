// QA-only. Materialize after production build, in disposable A and B source
// roots. Real owned Win32 HWND, memory DC/DIB and product drawContent/place
// functions; no global cursor, input, display, installation or user files.
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"runtime"
	"testing"
	"time"
	"unsafe"
)

type nativePaintFixture struct {
	windows [2]uintptr
	dc, dib, previous uintptr
	bits []uint32
}
func newPaintFixture(t *testing.T) *nativePaintFixture {
	t.Helper()
	f:=&nativePaintFixture{}
	success:=false
	defer func(){if !success {f.close()}}()
	instance:=call(k,"GetModuleHandleW",0)
	pid,tid:=call(k,"GetCurrentProcessId"),call(k,"GetCurrentThreadId")
	scene=NewScene()
	pref=settings{}
	hidden,pinned,cardUp=false,false,false
	ox,oy,scale=0,0,1
	keys=[2]int{-1,-1}
	shown=[2]int{-1,-1}
	for i,p:=range scene.Pets {
		h:=call(u,"CreateWindowExW",0,txt("STATIC"),txt("PixelDuet QA owned memory draw"),0x80000000,0,0,64,56,0,0,instance,0)
		if h==0 {t.Fatal("CreateWindowExW")}
		f.windows[i]=h
		var owner uint32
		if call(u,"GetWindowThreadProcessId",h,ptr(&owner))!=tid || uintptr(owner)!=pid || call(u,"IsWindowVisible",h)!=0 {t.Fatal("HWND not owned hidden same thread")}
		var r rect
		if call(u,"GetClientRect",h,ptr(&r))==0 || r!=(rect{0,0,64,56}) {t.Fatalf("client geometry %#v",r)}
		oldRects[i]=rect{ox+dim(p.X),oy+dim(stageH-56-p.Y),dim(64),dim(56)}
	}
	pets=f.windows
	f.dc=call(g,"CreateCompatibleDC",0)
	if f.dc==0 {t.Fatal("CreateCompatibleDC")}
	info:=bmp{Size:40,Width:64,Height:-56,Planes:1,Bits:32}
	var bits unsafe.Pointer
	f.dib=call(g,"CreateDIBSection",f.dc,ptr(&info),0,ptr(&bits),0,0)
	if f.dib==0 || bits==nil {t.Fatal("CreateDIBSection")}
	f.previous=call(g,"SelectObject",f.dc,f.dib)
	if f.previous==0 || f.previous==^uintptr(0) {t.Fatal("SelectObject")}
	f.bits=unsafe.Slice((*uint32)(bits),64*56)
	place()
	for _, h:=range f.windows { if call(u,"IsWindowVisible",h)!=0 {t.Fatal("fixture unexpectedly shown")} }
	success=true
	return f
}
func(f *nativePaintFixture) close(){
	if f.previous!=0 && f.previous!=^uintptr(0){call(g,"SelectObject",f.dc,f.previous)}
	if f.dib!=0 {call(g,"DeleteObject",f.dib)}
	if f.dc!=0 {call(g,"DeleteDC",f.dc)}
	for _,h:=range f.windows{if h!=0{call(u,"DestroyWindow",h)}}
	pets=[2]uintptr{}
}
func(f *nativePaintFixture) verify(t *testing.T,i int) {
	t.Helper()
	for j:=range f.bits{f.bits[j]=0x12345678}
	drawContent(f.windows[i],f.dc,i)
	if call(g,"GdiFlush")==0 {t.Fatal("GdiFlush")}
	frame:=scene.Pets[i].Frame
	var oracle [4*H*W]byte
	if err:=cycle(i,pref.Outfits[i],scene.Pets[i].Pose,oracle[:]);err!=nil || !bytes.Equal(oracle[:],cached[i][:]) {t.Fatal("actual cycle does not equal original standalone decoder",err)}
	for y:=0;y<56;y++ {
		for x:=0;x<64;x++ {
			v:=oracle[frame*H*W+(y/2)*W+x/2]
			want:=uint32(0xff00ff)
			if v!=0 {want=lib.Palette[v]}
			got:=f.bits[y*64+x]&0xffffff
			if got!=want&0xffffff {t.Fatalf("native pixel pet %d outfit %d pose %d frame %d %d,%d: %08x vs %08x",i,pref.Outfits[i],scene.Pets[i].Pose,frame,x,y,got,want)}
		}
	}
}
func TestOwnedNativePaintEverySprite(t *testing.T){
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	f:=newPaintFixture(t)
	defer f.close()
	frameCount,pixelCount:=0,0
	// Every pose, outfit, pet, 4 source frames; nonsequential to expose
	// stale frame cache and cross-pet or stale-costume errors.
	for look:=range lib.Looks {
		for pose:=range lib.Poses {
			for i:=range pets {
				pref.Outfits[i],scene.Pets[i].Pose=look,pose
			}
			place()
			for _,frame:=range []int{3,0,1,2} {
				for i:=range pets {
					scene.Pets[i].Frame=frame
					place()
					f.verify(t,i)
					frameCount++
					pixelCount+=64*56
				}
			}
		}
	}
	if frameCount!=4224 || pixelCount!=15138816{t.Fatal(frameCount,pixelCount)}
	t.Logf("NATIVE_PAINT_COMPLETE frames=%d pixels=%d owned_hidden=2",frameCount,pixelCount)
}

type paintCounters struct{
	ThreadCPU,ProcessCPU uint64
	ThreadCycles,ProcessCycles uint64
}
func paintSnapshot(t *testing.T) paintCounters{
	t.Helper()
	hthread,hproc:=call(k,"GetCurrentThread"),call(k,"GetCurrentProcess")
	var out paintCounters
	var creation,exit,kernel,user uint64
	if call(k,"GetThreadTimes",hthread,ptr(&creation),ptr(&exit),ptr(&kernel),ptr(&user))==0 {t.Fatal("GetThreadTimes")}
	out.ThreadCPU=kernel+user
	if call(k,"GetProcessTimes",hproc,ptr(&creation),ptr(&exit),ptr(&kernel),ptr(&user))==0 {t.Fatal("GetProcessTimes")}
	out.ProcessCPU=kernel+user
	if call(k,"QueryThreadCycleTime",hthread,ptr(&out.ThreadCycles))==0 || call(k,"QueryProcessCycleTime",hproc,ptr(&out.ProcessCycles))==0 {t.Fatal("native cycle counter")}
	return out
}
func TestOwnedNativePaintCounters(t *testing.T){
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	f:=newPaintFixture(t)
	defer f.close()
	for _,prof:=range []struct{name string;n int;switchPose bool}{
		{"repeat-current-cycle",120000,false},
		{"pose-costume-transitions",48000,true},
	} {
		// Fixed warmup identical between A/B; no change to Go GC policy,
		// system timer, process affinity, display, or actual user-visible app.
		for j:=0;j<240;j++{
			i:=j%2
			scene.Pets[i].Frame=(j/6)%4
			drawContent(f.windows[i],f.dc,i)
		}
		if call(g,"GdiFlush")==0 {t.Fatal("warmup flush")}
		var m0,m1 runtime.MemStats
		runtime.ReadMemStats(&m0)
		before:=paintSnapshot(t)
		clock:=time.Now()
		transitions:=0
		for j:=0;j<prof.n;j++ {
			if prof.switchPose && j%24==0 {
				slot:=j/24
				for i:=range pets {
					pref.Outfits[i]=(slot+i)%len(lib.Looks)
					scene.Pets[i].Pose=(slot*13+i*7)%len(lib.Poses)
				}
				place()
				transitions++
			}
			i:=j%2
			scene.Pets[i].Frame=(j/6)%4
			drawContent(f.windows[i],f.dc,i)
		}
		if call(g,"GdiFlush")==0 {t.Fatal("measured flush")}
		wall:=time.Since(clock)
		after:=paintSnapshot(t)
		runtime.ReadMemStats(&m1)
		if after.ThreadCPU<before.ThreadCPU || after.ProcessCPU<before.ProcessCPU ||
		   after.ThreadCycles<=before.ThreadCycles || after.ProcessCycles<=before.ProcessCycles ||
		   m1.TotalAlloc<m0.TotalAlloc || wall<=0 {t.Fatal("counter went backwards")}
		for i:=range pets{f.verify(t,i)}
		row:=map[string]any{"profile":prof.name,"paints":prof.n,"transition_batches":transitions,
			"thread_cpu_100ns":after.ThreadCPU-before.ThreadCPU,
			"process_cpu_100ns":after.ProcessCPU-before.ProcessCPU,
			"thread_cycles":after.ThreadCycles-before.ThreadCycles,
			"process_cycles":after.ProcessCycles-before.ProcessCycles,
			"wall_ns":wall.Nanoseconds(),"total_alloc_bytes":m1.TotalAlloc-m0.TotalAlloc,
			"owned_hidden":2,"pixel_check_after":true}
		raw,e:=json.Marshal(row)
		if e!=nil{t.Fatal(e)}
		fmt.Println("PIXELDUET_NATIVE_PAINT",string(raw))
	}
}
