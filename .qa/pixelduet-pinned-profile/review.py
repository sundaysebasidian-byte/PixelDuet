"""Read-only actual ordinary pinned workload/diagnostic reader. No release or general CPU claim."""
from pathlib import Path
import sys,json,hashlib,math,statistics,ntpath,struct,zlib,re
from oracle import Oracle,rgb_png,uncompress,paeth
def need(v,m):
 if not v:raise ValueError(m)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def obj(p):return json.loads(p.read_text(encoding="utf-8-sig"))
def num(v):return type(v) in (int,float) and math.isfinite(v)
def samepath(a,b):return ntpath.normcase(ntpath.normpath(a))==ntpath.normcase(ntpath.normpath(b))
def validate_cleanup(d,end,pid,birth):
 p=d/'cleanup-trace.json';need(sha(p)==end['cleanupSHA256'],'exact cleanup trace hash')
 x=obj(p);need(x['closedPID']==pid and x['closedBirth']==birth and x['exit']==0 and x['originalOwnerHandleReleased'] is True and x['forced'] is False and x['foreign'] is False and x['remaining']==0 and x['controller']==0 and x['clean'] is True,'actual exact normal released owner')
 rows=x['trace'];need(type(rows) is list and 0<len(rows)<=100 and rows[-1]['Processes']==[] and rows[-1]['Controller']==0 and rows[-1]['ControllerPID']==0,'actual final zero windows/processes')
 last=-1
 for r in rows:
  need(num(r['AtMS']) and last<=r['AtMS']<=5500 and r['Foreign'] is False and r['ControllerPID'] in (0,pid),'actual bounded cleanup observation')
  last=r['AtMS'];need(type(r['Processes']) is list,'actual remaining process inventory')
  for q in r['Processes']:
   need(q['PID']==pid and type(q['BirthReadable'])is bool and type(q['ExitReadable'])is bool and (q['CreatedFileTime']==birth if q['BirthReadable'] else q['CreatedFileTime'] is None) and (type(q['HasExited']) is bool if q['ExitReadable'] else q['HasExited'] is None),'actual no unknown remaining identity')
 return rows
def card(p,h):
 need(sha(p)==h and 0<p.stat().st_size<1000000,"actual pinned card pin")
 b=p.read_bytes();need(b[:8]==b"\x89PNG\r\n\x1a\n","actual card PNG")
 i=8;raw=[];size=None;done=False
 while i<len(b):
  need(i+12<=len(b),"PNG bounds");n=struct.unpack_from(">I",b,i)[0];k=b[i+4:i+8];v=b[i+8:i+8+n];need(i+12+n<=len(b) and zlib.crc32(k+v)&0xffffffff==struct.unpack_from(">I",b,i+8+n)[0],"actual card CRC");i+=12+n
  if k==b"IHDR":
   w,h,bd,col,c,f,inter=struct.unpack(">IIBBBBB",v);need((w,h)==(200,120) and bd==8 and col in (2,6) and c==f==inter==0,"actual pinned geometry");size=(w,h,3 if col==2 else 4)
  elif k==b"IDAT":raw.append(v)
  elif k==b"IEND":need(i==len(b) and n==0,"actual PNG terminal");done=True;break
  else:need(k[0]&32!=0,"actual critical PNG")
 need(done and size and raw,"actual card complete")
 w,h,ch=size;stride=w*ch;data=uncompress(b"".join(raw),h*(stride+1));prev=bytearray(stride);colors=set()
 for y in range(h):
  f=data[y*(stride+1)];need(f<=4,"actual card filter")
  row=bytearray(data[y*(stride+1)+1:(y+1)*(stride+1)])
  for x in range(stride):
   a=row[x-ch] if x>=ch else 0;b0=prev[x];c=prev[x-ch] if x>=ch else 0
   if f:row[x]=(row[x]+(a if f==1 else b0 if f==2 else (a+b0)//2 if f==3 else paeth(a,b0,c)))&255
  for x in range(0,stride,ch):colors.add(bytes(row[x:x+3]))
  prev=row
 need(len(colors)>4,"actual pinned card not blank")
 return len(colors)
def counter(q,pid,birth):
 need(q["PID"]==pid and q["CreatedFileTime"]==birth and all(type(q[k])is int and q[k]>=0 for k in ("CPU100ns","ProcessCycles","WS","Private","GDI","UserObjects")) and q["WS"]>0 and q["Private"]>0 and q["WS"]%4096==q["Private"]%4096==0,"actual typed process counters")
 return q
def monotone(rows):
 need(all(a["CPU100ns"]<=b["CPU100ns"] and a["ProcessCycles"]<=b["ProcessCycles"] for a,b in zip(rows,rows[1:])),"actual monotonic counters")
def census(p,pid,birth):
 x=obj(p);need(x["PageSize"] in (4096,8192,16384,32768,65536) and 1<=x["RegionCount"]<=65536,"actual bounded memory regions")
 for k in ("Before","After"):
  v=x[k];need(v["PID"]==pid and str(v["CreatedFileTime"])==birth and v["WorkingSetBytes"]>0 and v["PrivateCommitBytes"]>0,"actual census exact owner")
 need(x["Before"]["CPU100ns"]<=x["After"]["CPU100ns"],"actual census continuity")
 buckets=[x[k] for k in ("PrivatePages","ImagePages","MappedPages")]
 need(sum(a["VirtualCommit"] for a in buckets)==x["QueriedCommittedBytes"] and 0<x["QueriedCommittedBytes"]<=512*1024*1024,"actual complete committed roster")
 for a in buckets:need(a["Resident"]==a["ResidentPrivate"]+a["ResidentShareable"] and a["ResidentShared"]<=a["ResidentShareable"] and a["Resident"]<=a["VirtualCommit"],"actual page accounting")
 return x
def pixels(oracle,d,rows,prefix,expected=None):
 need(len(rows)==2,"actual two owned pets")
 out=[]
 for pet,f in enumerate(rows):
  n=f"{prefix}-{pet}.png";p=d/n;need(f["Pet"]==pet and f["Name"]==n and sha(p)==f["SHA256"],"actual image pin")
  found=oracle.identify(p,pet);need(found and any(frame==0 for _,frame in found),"actual reduced art frame0")
  if expected is not None:
   pose=expected[1] if pet==expected[0] else 0
   need((pose,0) in found,"actual expected reduced frame0")
  out.append({"sha":f["SHA256"],"rgbSHA256":hashlib.sha256(rgb_png(p)).hexdigest(),"matches":found})
 return out
def ambient(v,w):
 need(len(v)==len(w)==5 and v[3]==w[3]>0,"actual ambient same memory")
 d=[w[k]-v[k] for k in range(3)];need(min(d)>=0 and d[1]+d[2]>0 and d[0]<=d[1]+d[2],"actual ambient counters")
 return 100*(1-d[0]/(d[1]+d[2]))
def metric(v,quantum=0):
 # Fixed A,A,B,B,A order. Observe A/A drift before paired A1/B2 and B3/A4.
 a0,a1,b2,b3,a4=v[:5];aa=abs(a1-a0);floor=max(aa,quantum)
 r=[b2/a1 if a1 else None,b3/a4 if a4 else None];improvements=[a1-b2,a4-b3]
 return {"ordered":v[:5],"AA_drift":aa,"effectFloor":floor,"AB_ratio":r[0],"BA_ratio":r[1],"bothLowerBeyondAAAndResolution":min(improvements)>floor,"both20Percent":min(improvements)>floor and all(x is not None and x<=.8 for x in r)}
def phaseMetrics(rows,elapsed):
 monotone(rows);need(60000<=elapsed<=62500,"actual same fixed one-minute workload")
 return {"cpu100ns":rows[-1]["CPU100ns"]-rows[0]["CPU100ns"],"cycles":rows[-1]["ProcessCycles"]-rows[0]["ProcessCycles"],"cpu100nsNormalized60":(rows[-1]["CPU100ns"]-rows[0]["CPU100ns"])*60000/elapsed,"cyclesNormalized60":(rows[-1]["ProcessCycles"]-rows[0]["ProcessCycles"])*60000/elapsed,"WSMedian":statistics.median(x["WS"] for x in rows),"PrivateMedian":statistics.median(x["Private"] for x in rows),"WSPeak":max(x["WS"] for x in rows),"PrivatePeak":max(x["Private"] for x in rows)}
def native_profile(p,label):
 x=obj(p);need(x["schema"]=="pixelduet-pinned-actual-native-profile-v1" and x["label"]==label and x["complete"] is True and x["remaining"]==0 and len(set(x["owned"]))==4 and x["cursorBefore"]==x["cursorAfter"] and x["foregroundBefore"]==x["foregroundAfter"],"actual native fixture owned windows")
 events=x["events"];need(len(events)>0 and all(a["MS"]<=b["MS"] for a,b in zip(events,events[1:])),"actual ordered native events")
 ctl,_,_,ca=x["owned"];r=[v for v in events if v["Phase"]=="pinned-static" and v["Message"]==0x113 and v["Window"]==ctl and v["Param"]==1];s=x["static"];samples=[s["samples"][0]]
 for v in r:
  if v["Sample"]!=samples[-1]:samples.append(v["Sample"])
 need(len(r)==s["callbacks"] and samples==s["samples"] and max(b-a for a,b in zip(samples,samples[1:]))==s["maxGapNS"] and s["maxGapNS"]<=2500000000 and len(samples)>=8,"actual pinned timer and sample replay")
 need(sum(v["Phase"]=="pinned-static" and v["Message"]==0xf and v["Window"]==ca for v in events)==s["cardPaints"]>=7,"actual native card paint")
 a=x["auto"];origin=a["originMS"];wakes=[v for v in events if v["Phase"]=="pinned-autoplay" and v["Message"]==0x113 and v["Window"]==ctl and v["MS"]>=origin];first=next(v for v in wakes if v["Step"]>0 and v["Running"]);need(abs(first["MS"]-origin-a["firstActionMS"])<1e-8 and wakes.index(first)+1==a["callbacksUntilAction"],"actual autoplay event and deadline")
 need(x["hoverNoWake"] is True and x["press"]["actualDownUp"] and x["press"]["settled"] and x["press"]["cardRetained"],"actual retained input")
 need(x["ordinary"]["normalScenePolicyQAOnly"] is True and x["ordinary"]["actualActions"]==[(13+13*(k//2+(1 if k%2==0 else 0)))%48 for k in range(20)] and len(x["ordinary"]["actualActions"])==20 and x["ordinary"]["petPaints"]>0,"actual full-motion QA ordinary actions and paint")
 for name in ("runtimeInitial","runtimeWarm","runtimeAfterPinned","runtimeAfterOrdinary","runtimeAfterScavenge"):
  q=x[name];need(all(type(q[k]) is int and q[k]>=0 for k in ("privateBytes","workingSetBytes","heapSys","heapReleased","heapIdle","sys","procs","cpuCount","numGC")) and q["privateBytes"]>0 and q["workingSetBytes"]>0 and q["heapReleased"]<=q["heapIdle"]<=q["heapSys"]<=q["sys"],"actual diagnostic Go stats")
 return {"staticCallbacks":s["callbacks"],"sampleCount":len(samples),"cardPaints":s["cardPaints"],"autoCallbacks":a["callbacksUntilAction"],"firstAutoMS":a["firstActionMS"],"memory":{k:v for k,v in x.items() if k.startswith("runtime")},"ordinaryActions":len(x["ordinary"]["actualActions"])}
def main(root,binding,art):
 c=obj(binding);resources=root/"resources";t=obj(resources/"terminal.json");seq=t["sequence"]
 need(t["status"]=="ACTUAL_PINNED_RESOURCE_COHORT_COMPLETE" and seq in (["A","A","B","B","A"],["A","A","B","B","A","G"]) and t["bindingSHA256"]==sha(binding) and t["productionApproval"] is False and t["globalInputChanged"] is False,"actual one cohort terminal")
 o=Oracle(art);results=[];cpu_steps=[]
 for i,l in enumerate(seq):
  d=resources/f"run-{i}-{l}";r=obj(d/"actual.json");end=obj(d/"terminal.json");own=obj(d/"owner-image.json");pid=r["PID"];birth=r["birth"];h=c["candidateSHA256" if l=="B" else "baselineSHA256"];n=c["candidateBytes" if l=="B" else "baselineBytes"]
  need(r["index"]==end["index"]==i and r["label"]==end["label"]==l and end["PID"]==pid and end["completed"] is True and end["problem"] is None and r["cursorUnchanged"] is True and r["foregroundUnchanged"] is True and r["dpi"]==96,"actual same owner, geometry, policies")
  validate_cleanup(d,end,pid,birth)
  need(r["ownerSHA256"]==sha(d/"owner-image.json") and own["Passed"] is True and own["Stage"]=="complete" and own["PID"]==pid and own["CreatedFileTime"]==birth and samepath(own["ExpectedFinalPath"],own["ObservedFinalPath"]) and own["ExpectedFileID"]==own["ObservedFileID"] and own["ExpectedSHA256"]==own["ObservedSHA256"]==h and own["ExpectedBytes"]==own["ObservedBytes"]==n,"actual exact executable file identity")
  prefs=obj(d/"profile/PixelDuet/preferences.json");need(prefs["Behavior"]==1 and prefs["Reduce"] is True and prefs["Automatic"] is False and prefs["Outfits"]==[0,0],"actual isolated fixed workload preference")
  p=d/"idle-phase.json";need(sha(p)==r["idlePhaseSHA256"],"actual idle pin");idle=obj(p);duration=30000 if l=="G" else 60000
  need(idle["minimumMS"]==duration and duration<=idle["elapsedMS"]<=duration+2500 and [v["due"] for v in idle["samples"]]==list(range(0,duration+1,5000)) and all(v["due"]<=v["at"]<=v["due"]+1500 for v in idle["samples"]),"actual aligned idle interval")
  ic=[counter(v["Counters"],pid,birth) for v in idle["samples"]];monotone(ic)
  cpu_steps += [b["CPU100ns"]-a["CPU100ns"] for a,b in zip(ic,ic[1:]) if b["CPU100ns"]>a["CPU100ns"]]
  pixels(o,d,idle["start"],"idle-start");pixels(o,d,idle["end"],"idle-end");card(d/"card-idle-end.png",idle["cardSHA256"])
  p=d/"idle-memory-census.json";need(sha(p)==r["idleCensusSHA256"],"actual memory census pin");im=census(p,pid,birth)
  x={"index":i,"label":l,"pid":pid,"power":r["power"],"motion":r["motion"],"dpi":r["dpi"],"startupMS":r["startupMS"],"idleMemoryCensus":im,"idleAmbientCPU":ambient(idle["ambientStart"],idle["ambientEnd"])}
  if l=="G":
   need(r["schedulerEnvDiagnostic"] is True and r["activePhaseSHA256"] is None,"actual distinct scheduler diagnostic")
   x["diagnosticIdle"]={"WSMedian":statistics.median(v["WS"] for v in ic),"PrivateMedian":statistics.median(v["Private"] for v in ic),"elapsedMS":idle["elapsedMS"]};results.append(x);continue
  need(r["schedulerEnvDiagnostic"] is False,"no scheduler mutation in actual paired processes")
  x["idle"]=phaseMetrics(ic,idle["elapsedMS"]);p=d/"active-phase.json";need(sha(p)==r["activePhaseSHA256"],"actual active pin");a=obj(p)
  need(a["count"]==20 and len(a["actions"])==20 and a["minimumMS"]==60000 and sha(d/"active-journal.jsonl")==a["journalSHA256"],"actual native action roster/journal")
  j=[json.loads(line) for line in (d/"active-journal.jsonl").read_text(encoding="utf-8-sig").splitlines()];need(len(j)==40,"actual journal complete")
  actions=[];cs=[counter(a["start"],pid,birth)];prev=0
  for k,b in enumerate(a["actions"]):
   need(b["index"]==k and b["pet"]==k%2 and b["due"]==250+k*2900 and prev<=b["BeginMS"]<=b["EndMS"] and b["due"]<=b["BeginMS"]<=b["due"]+1500 and b["EndMS"]-b["BeginMS"]>=250,"actual relative action timing")
   need(j[k*2]=={"status":"begin","index":k,"due":b["due"],"actualStartMS":b["BeginMS"],"pet":b["pet"]} and j[k*2+1]=={"status":"end","row":b},"actual exact action receipt join")
   actions.append(pixels(o,d,b["Pictures"],"action-"+str(k),o.expected_step(k)));cs.append(counter(b["Counters"],pid,birth));prev=b["EndMS"]
  cs.append(counter(a["end"],pid,birth));monotone(cs);cpu_steps += [b["CPU100ns"]-a["CPU100ns"] for a,b in zip(cs,cs[1:]) if b["CPU100ns"]>a["CPU100ns"]]
  card(d/"card-active-end.png",a["cardSHA256"]);p=d/"active-memory-census.json";need(sha(p)==r["activeCensusSHA256"],"actual active census pin")
  x["activeMemoryCensus"]=census(p,pid,birth);x["active"]=phaseMetrics(cs,a["elapsedMS"])
  x["activeAmbientCPU"]=ambient(a["ambientStart"],a["ambientEnd"]);x["actionFrames"]=actions;results.append(x)
 need(all((x["power"],x["motion"],x["dpi"])==(results[0]["power"],results[0]["motion"],results[0]["dpi"]) for x in results),"actual fixed power/motion/DPI")
 # Compare exact pixel hashes across the five comparable workloads; ambiguous
 # same-art poses are explicitly not standalone proof of unique dispatch.
 framehash=lambda x:[[p["rgbSHA256"] for p in a] for a in x["actionFrames"]]
 need(all(framehash(x)==framehash(results[0]) for x in results[:5]),"actual comparable frame bytes")
 observed=math.gcd(*cpu_steps) if cpu_steps else None
 quantum=max(156250,observed or 0) # conservative previously measured process-time quantum.
 metrics={}
 for phase in ("idle","active"):
  metrics[phase]={name:metric([x[phase][name] for x in results[:5]],quantum if name=="cpu100nsNormalized60" else 4096 if "WS" in name or "Private" in name else 0) for name in ("cpu100nsNormalized60","cyclesNormalized60","WSMedian","PrivateMedian","WSPeak","PrivatePeak")}
 profiles={l:native_profile(root/l/"profile-native.json",l) for l in ("A","B")}
 need(profiles["B"]["staticCallbacks"]<profiles["A"]["staticCallbacks"] and profiles["B"]["autoCallbacks"]<profiles["A"]["autoCallbacks"],"actual scoped pinned event improvement")
 for l in ("A","B"):
  r=obj(root/l/"native.json");need(r["complete"] is True and r["windowsRemaining"]==0,"actual existing reduced motion native regression")
 digest={"status":"ACTUAL_PINNED_NATIVE_AND_RESOURCE_DIAGNOSTIC_NOT_RELEASE","productionApproval":False,"comparisonScope":"Actual owned product with pinned card, reduced preference, 60s quiet and 20 ordinary actions/60s; CPU process time not all users or all motion modes","observedCPUQuantum100ns":observed,"conservativeCPUResolution100ns":quantum,"metrics":metrics,"nativeProfiles":profiles,"runs":results,"cyclesDescriptiveNotCPUTime":True,"schedulerGDiagnosticOnly":len(seq)==6,"fullMotionNativeSourceFixtureOnly":True}
 (root/"qualification.json").write_text(json.dumps(digest,indent=2),encoding="utf-8")
 print("ACTUAL COMPLETE scoped pinned callbacks",profiles["A"]["staticCallbacks"],profiles["B"]["staticCallbacks"],"autoplay",profiles["A"]["autoCallbacks"],profiles["B"]["autoCallbacks"],"CPU/WS numerical metrics recorded, no release authorization")
if __name__=="__main__":main(Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[3]))
