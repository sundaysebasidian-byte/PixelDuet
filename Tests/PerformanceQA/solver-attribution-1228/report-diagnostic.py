"""Fail-closed diagnostic raw receipt; not an uninstrumented performance gate."""
from pathlib import Path
import hashlib,json,statistics,math,re,sys
ORDER=("01-head-manual","02-head-lifecycle","03-candidate-lifecycle","04-head-lifecycle")
LIFES={"desktop_launch","sampler_enable","vitals_delivery","updater_start","updater_schedule_wake"}
FIELDS={"count","inclusiveWallNs","inclusiveMainThreadCPUNs","exclusiveWallNs","exclusiveMainThreadCPUNs"}
SAMPLER={"completed","wallNs","threadCPUNs","inFlightAtFinish"}
MEMORY={"physicalFootprint","resident","internal","external","compressed","reusable","device"}
ANCHORS={"beforeDesktop","afterDesktop","afterShow","afterWarm"}
def need(ok,label):
 if not ok:raise ValueError(label)
def intn(x):return type(x)is int and x>=0
def finite(x):return type(x) in (float,int) and math.isfinite(x)
def sha(b):return hashlib.sha256(b).hexdigest()
def mem(v):return type(v)is dict and set(v)==MEMORY and all(intn(x)for x in v.values()) and v["physicalFootprint"]>0 and v["resident"]>0
def rec(v,mode):
 need(set(v)=={"schema","mode","iccSHA256","lifecycle","lowPowerMode","systemReduceMotion","memoryAnchors","phases","diagnosticOnly","updaterNetworkAllowed"},"record_schema")
 need(v["schema"]=="pixelduet-solver-diagnostic-v1" and v["mode"]==mode and v["diagnosticOnly"] is True and v["updaterNetworkAllowed"] is False,"record_scope")
 need(re.fullmatch("[0-9a-f]{64}",v["iccSHA256"]) is not None and v["iccSHA256"]!="0"*64,"icc")
 need(v["lowPowerMode"] is False and v["systemReduceMotion"] is False,"host_flags")
 life=v["lifecycle"];need(type(life)is dict and all(intn(x)for x in life.values()),"lifecycle_types")
 if mode=="manual":need(life=={},"manual_lifecycle")
 else:need(LIFES<=set(life) and life["desktop_launch"]==life["sampler_enable"]==life["updater_start"]==1 and life["vitals_delivery"]>=2 and life["updater_schedule_wake"]>=1,"lifecycle_required")
 need(set(v["memoryAnchors"])==ANCHORS and all(mem(x)for x in v["memoryAnchors"].values()),"memory_anchors")
 need(set(v["phases"])=={"quiet","active"},"phase_roster")
 out={}
 for phase,row in v["phases"].items():
  need(set(row)=={"elapsed","cpuSeconds","completedFrames","explicitActions","footprintBytes","memorySamples","trace"},"phase_schema")
  need(finite(row["elapsed"]) and 23.9<=row["elapsed"]<25.5 and finite(row["cpuSeconds"]) and row["cpuSeconds"]>=0,"sample_window")
  need(intn(row["completedFrames"]) and intn(row["explicitActions"]),"action_frame_types")
  need(row["explicitActions"]==(12 if phase=="active"else 0) and (phase!="active"or row["completedFrames"]>=24),"action_frame_gate")
  need(len(row["footprintBytes"])==24 and all(intn(x) and x>0 for x in row["footprintBytes"]),"footprint")
  need(len(row["memorySamples"])==24 and all(mem(x)for x in row["memorySamples"]) and [x["physicalFootprint"]for x in row["memorySamples"]]==row["footprintBytes"],"memory_breakdown")
  t=row["trace"];need(set(t)=={"phase","spans","counts","sampler"} and t["phase"]==phase,"trace_schema")
  spans,counts,sampler=t["spans"],t["counts"],t["sampler"]
  need(type(counts)is dict and all(type(k)is str and intn(x)for k,x in counts.items()),"counts")
  need(set(sampler)==SAMPLER and all(intn(x)for x in sampler.values()),"sampler")
  need(type(spans)is dict and all(re.fullmatch("[a-z_]+(/[a-z_]+)*",k) is not None for k in spans),"span_path")
  for k,s in spans.items():
   need(set(s)==FIELDS and all(intn(x)for x in s.values()) and s["count"]>0,"span_row")
   need(s["inclusiveMainThreadCPUNs"]>=s["exclusiveMainThreadCPUNs"] and s["inclusiveWallNs"]>=s["exclusiveWallNs"],"span_order")
   if "/" in k:need(k.rsplit("/",1)[0] in spans,"span_ancestry")
   child=[v for p,v in spans.items()if p.rsplit("/",1)[0]==k and "/"in p]
   need(s["inclusiveWallNs"]==s["exclusiveWallNs"]+sum(v["inclusiveWallNs"]for v in child) and
        s["inclusiveMainThreadCPUNs"]==s["exclusiveMainThreadCPUNs"]+sum(v["inclusiveMainThreadCPUNs"]for v in child),"span_partition")
  solver="timer_callback/solver_update"
  solverCalls=spans.get(solver,{}).get("count",0);timer=spans.get("timer_callback",{}).get("count",0)
  need(solverCalls==row["completedFrames"]==timer,"solver_frame_contract")
  if phase=="active":
   need(solver+"/scene_update"in spans and solver+"/scene_finish"in spans and counts.get("native_velocity_get",0)>0 and counts.get("native_position_get",0)>0,"active_native_stages")
  if mode=="manual":need(counts.get("manual_pump_call",0)>=500 and all(x==0 for x in sampler.values()),"manual_scope")
  else:need(counts.get("manual_pump_call",0)==0 and sampler["completed"]>0,"lifecycle_sampler_scope")
  need(counts.get("main_before_wait",0)>0 and counts.get("main_after_wait",0)>0,"loop_observer")
  sol=spans.get(solver);f=solverCalls
  out[phase]={"frames":f,"actions":row["explicitActions"],
     "processCPUPercent_DIAGNOSTIC_ONLY":100*row["cpuSeconds"]/row["elapsed"],
     "medianFootprint_DIAGNOSTIC_ONLY":statistics.median(row["footprintBytes"]),
     "memoryCategoryMedians_DIAGNOSTIC_ONLY":{k:statistics.median([x[k]for x in row["memorySamples"]])for k in sorted(MEMORY)},
     "pumpCalls":counts.get("manual_pump_call",0),"loopWakes":counts["main_after_wait"],
     "sampler":sampler,"nativeVelocityReads":counts.get("native_velocity_get",0),
     "nativePositionReads":counts.get("native_position_get",0),
     "solverExclusiveWallNsPerFrame":sol["exclusiveWallNs"]/f if sol and f else None,
     "solverExclusiveMainThreadCPUNsPerFrame":sol["exclusiveMainThreadCPUNs"]/f if sol and f else None}
 return out
def report(d):
 identities={};details={}
 for label in ORDER:
  p=d/(label+".json");q=d/(label+".stderr");e=d/(label+".exit")
  need(all(x.is_file()and not x.is_symlink()for x in (p,q,e)),"missing_raw_"+label)
  need(e.read_text()=="0\n","nonzero_"+label)
  mode="manual"if label.endswith("manual")else "lifecycle"
  stderr=q.read_text();terminations=stderr.splitlines().count("PIXEL_LIFECYCLE_TERMINATED")
  need(terminations==(0 if mode=="manual"else 1),"termination_"+label)
  need("QA_UNEXPECTED_NETWORK_UPDATE_CHECK" not in stderr,"network_guard")
  v=json.loads(p.read_bytes());details[label]=rec(v,mode);details[label]["memoryAnchors_DIAGNOSTIC_ONLY"]=v["memoryAnchors"]
  identities[label]={"icc":v["iccSHA256"],"json":sha(p.read_bytes()),"stderr":sha(q.read_bytes()),"exit":sha(e.read_bytes())}
 need(len({v["icc"]for v in identities.values()})==1,"cross_edition_icc")
 # Exactly one output record for each prescribed run, no extra. Build identities
 # and immutable source receipts are handled independently by the controller.
 need({p.name for p in d.glob("*.json")}=={label+".json"for label in ORDER},"extra_raw_record")
 return {"status":"DIAGNOSTIC_ONLY","nativeScope":"instrumented local desktop and real application delegate on hosted runner; updater network blocked before requests",
         "raw":identities,"details":details,"notes":["No instrumented CPU or footprint value qualifies as a product performance win.",
          "Original uninstrumented A/A+B and all CI/renderer/ICC gates must still pass before promotion."],
         "userWholeApplicationTargetCPUPercent":20,"userWholeApplicationTargetMemoryPercent":20,
         "userGoalAchieved":False,"releaseReady":False}
if __name__=="__main__":
 print(json.dumps(report(Path(sys.argv[1])),sort_keys=True,indent=2))
