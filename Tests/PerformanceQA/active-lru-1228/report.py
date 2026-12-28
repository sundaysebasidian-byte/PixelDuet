#!/usr/bin/env python3
"""Strict raw custody/guard/paired gates. Instrumented measurements are never scored."""
from pathlib import Path
import hashlib,json,math,re,shutil,statistics,struct,subprocess,sys,zlib

SEQUENCE=("base","head","candidate","candidate","head","base",
          "candidate","head","base","base","head","candidate")
TRIALS=[f"aa{i:02d}-head" for i in range(1,5)]+[f"{i:02d}-{side}" for i,side in enumerate(SEQUENCE,1)]
GUARDS=("warm","quiet-before","quiet-after","active-before","active-after")
MODES=("quiet","active")
REQUIRED_KEYS={"elapsed","cpuSeconds","cpuPercentOfOneCore","footprintBytes","completedFrames","explicitActions"}
CATALOG=("ci-01-art","ci-02-build","ci-03-unit","ci-04-scene","ci-05-motion","ci-06-wardrobe",
         "ci-07-placement-texture","ci-08-image-cache","ci-09-color-relabel","ci-10-desktop")
SIDES=("base","head","candidate")
PROFILE_RE=re.compile(r"PIXEL_PRIMARY_PROFILE (warm|quiet-before|quiet-after|active-before|active-after) ([0-9a-f]{64})")
TRACE_PREFIX="PIXEL_CACHE_TRACE "

def fail(msg): raise ValueError(msg)
def require(ok,msg):
    if not ok: fail(msg)
def no_duplicates(pairs):
    out={}
    for k,v in pairs:
        require(k not in out,"duplicate JSON field: "+k)
        out[k]=v
    return out
def parse(raw):
    return json.loads(raw,object_pairs_hook=no_duplicates,parse_constant=lambda c:fail("invalid constant: "+c))
def digest(b): return hashlib.sha256(b).hexdigest()
def fnum(v): return type(v) in (float,int) and math.isfinite(v)
def uint(v): return type(v) is int and v>=0
def med(xs): return statistics.median(xs)
def pct_change(before,after):
    require(before>0,"zero reference metric")
    return 100*(after-before)/before
def reduction(before,after): return -pct_change(before,after)
def sym_noise(a,b):
    require(a+b>0,"zero reference noise metric")
    return 200*abs(a-b)/(a+b)

def validate_exit(path):
    raw=path.read_bytes();require(raw==b"0\n",f"nonzero/malformed actual exit: {path}")
    return digest(raw)
def verify_roster(folder,stems):
    expected={s+e for s in stems for e in (".json",".stderr",".exit")}
    actual={p.name for p in folder.iterdir()}
    require(expected==actual,f"unexpected/missing raw files {folder}: {sorted(actual-expected)} / {sorted(expected-actual)}")
def read_trial(folder,stem,diagnostic=False):
    p=folder/stem
    raw=p.with_suffix(".json").read_bytes(); err=p.with_suffix(".stderr").read_bytes()
    exit_sha=validate_exit(p.with_suffix(".exit"))
    d=parse(raw);require(set(d)==set(MODES),f"{stem} modes")
    for mode in MODES:
        r=d[mode];require(set(r)==REQUIRED_KEYS,f"{stem}/{mode} keys")
        require(fnum(r["elapsed"]) and 23.9<=r["elapsed"]<25.5,f"{stem}/{mode} elapsed")
        require(fnum(r["cpuSeconds"]) and r["cpuSeconds"]>=0,f"{stem}/{mode} cpuSeconds")
        require(fnum(r["cpuPercentOfOneCore"]) and r["cpuPercentOfOneCore"]>=0,f"{stem}/{mode} cpu")
        require(abs(r["cpuPercentOfOneCore"]-100*r["cpuSeconds"]/r["elapsed"])<1e-6,f"{stem}/{mode} CPU mismatch")
        require(type(r["footprintBytes"]) is list and len(r["footprintBytes"])==24 and all(uint(x) and x>0 for x in r["footprintBytes"]),f"{stem}/{mode} footprint")
        require(uint(r["completedFrames"]) and (r["completedFrames"]==0 if mode=="quiet" else r["completedFrames"]>=24),f"{stem}/{mode} actual frames")
        require(uint(r["explicitActions"]) and r["explicitActions"]==(0 if mode=="quiet" else 12),f"{stem}/{mode} actions")
    profile=[]; traces=[]; other=[]
    for line in err.decode("utf-8",errors="strict").splitlines():
        if line.startswith("PIXEL_PRIMARY_PROFILE"):
            m=PROFILE_RE.fullmatch(line);require(m is not None,f"{stem} malformed profile")
            profile.append((m[1],m[2]))
        elif line.startswith(TRACE_PREFIX):
            require(diagnostic,f"{stem} instrumented output in primary benchmark")
            t=parse(line[len(TRACE_PREFIX):])
            require(set(t)=={"phase","counts","wallNanoseconds"},f"{stem} trace keys")
            require(type(t["counts"]) is dict and type(t["wallNanoseconds"]) is dict,f"{stem} trace buckets")
            require(all(uint(x) and x>0 for x in t["counts"].values()),f"{stem} invalid count")
            require(set(t["wallNanoseconds"]).issubset(t["counts"]) and all(uint(x) for x in t["wallNanoseconds"].values()),f"{stem} invalid wall")
            traces.append(t)
        elif line.startswith("PIXEL_CACHE_TRACE"): fail(f"{stem} malformed trace")
        else: other.append(line)
    require([g[0] for g in profile]==list(GUARDS),f"{stem} profile guard order")
    require(len({g[1] for g in profile})==1,f"{stem} profile change")
    if diagnostic:
        require([t["phase"] for t in traces]==list(MODES),f"{stem} missing/duplicate diagnostic trace")
    else: require(not traces,f"{stem} unexpected diagnostic trace")
    return {"stem":stem,"profile":profile[0][1],"raw":d,"trace":traces,
            "other_stderr_lines":len(other),"raw_sha256":digest(raw),"stderr_sha256":digest(err),"exit_sha256":exit_sha}

def stage_diag(side,item):
    quiet,active=[t["counts"] for t in item["trace"]]
    # Positive actual path proof, distinct from warm-only callback or fallback.
    required=("raw_frame_request","raw_decode_stitch","refresh_color","screen_profile_lookup",
              "destination_present","relabel_copy","contents_write","solver_update")
    # A correctly warmed cache can eliminate raw decode within an individual
    # short trace; this diverse 12-action fixture should exercise actual misses.
    require(all(active.get(k,0)>0 for k in required),f"{side} unexercised active stages")
    require(active.get("destination_nil",0)==0,f"{side} active color profile unavailable")
    require(active["screen_profile_lookup"]==active["destination_present"],f"{side} inconsistent destination samples")
    if side=="base":
        require(not any(k.startswith(("raw_lru_","color_lru_")) for k in active),f"{side} unexpected cache trace")
    else:
        for k in ("raw_lru_hit","raw_lru_miss","color_lru_hit","color_lru_miss","color_cache_request"):
            require(active.get(k,0)>0,f"{side} unexercised actual cache {k}")
        require(active["raw_lru_hit"]+active["raw_lru_miss"]==active["raw_frame_request"],f"{side} raw hit/miss count")
        require(active["color_lru_hit"]+active["color_lru_miss"]==active["color_cache_request"],f"{side} color hit/miss count")
    return {"active_stage_counts":active,"quiet_stage_counts":quiet,
            "wallNanoseconds_nonadditive":{t["phase"]:t["wallNanoseconds"] for t in item["trace"]},
            "not_performance_measurement":True}

def copy_projection(evidence,original,pair,items):
    name,old,new=pair; dest=evidence/"projections"/name
    dest.mkdir(parents=True,exist_ok=False)
    filtered=[x for x in items if x["side"] in (old,new)]
    actual_seq=[("old" if x["side"]==old else "new") for x in filtered]
    require(actual_seq==["old","new","new","old","new","old","old","new"],name+" original ABBA projection sequence")
    for i,(label,item) in enumerate(zip(actual_seq,filtered),1):
        for ext in (".json",".stderr"):
            shutil.copyfile(evidence/"active"/(item["stem"]+ext),dest/(f"{i:02d}-{label}"+ext))
    proc=subprocess.run([sys.executable,str(original),str(dest)],text=True,capture_output=True,check=True)
    (dest/"compare.stdout.txt").write_text(proc.stdout)
    (dest/"compare.stderr.txt").write_text(proc.stderr)
    q=parse((dest/"comparison.json").read_bytes())
    require(set(q)=={"active","quiet","scope","rows"},name+" original comparator report shape")
    require(len(q["rows"])==16,name+" missing original rows")
    return q

SOURCE_CHANGED={"Sources/PixelDuet/Art/PetSpriteArt.swift","Sources/PixelDuet/Desktop/PixelCanvas.swift"}
def check_source_pins(evidence,root):
    sets={}
    for side in SIDES:
        path=evidence/(side+"-compiled-source-pins.json")
        raw=path.read_bytes()
        pins=parse(raw)
        require(type(pins) is dict and len(pins)>=7,side+" incomplete source roster")
        require(all(isinstance(n,str) and n.startswith("Sources/PixelDuet/") and n.endswith(".swift")
                    and re.fullmatch(r"[0-9a-f]{64}",x) for n,x in pins.items()),side+" malformed source pin")
        ref={"base":"exact-base","head":"exact-head","candidate":"candidate"}[side]
        for n in SOURCE_CHANGED:
            require(pins.get(n)==digest((root/ref/Path(n).name).read_bytes()),side+" changed blob pin mismatch")
        sets[side]=pins
    require(set(sets["base"])==set(sets["head"])==set(sets["candidate"]),"compiled Swift source roster differs")
    for a,b in (("base","head"),("head","candidate")):
        require({n for n in sets[a] if sets[a][n]!=sets[b][n]}==SOURCE_CHANGED,"unexpected "+a+" -> "+b+" compiled source diff")
    return {side:{"count":len(sets[side]),"sha256":digest((evidence/(side+"-compiled-source-pins.json")).read_bytes())} for side in SIDES}

def png_receipt(path,dimensions):
    # Actual exported QA sheets are RGBA/RGB8, non-interlaced. Fail closed
    # on absent/corrupt/malformed image; independent visual review is still needed.
    buf=path.read_bytes(); require(buf[:8]==b"\x89PNG\r\n\x1a\n",path.name+" PNG signature")
    off=8; seen=[]; stream=[]
    while off<len(buf):
        require(off+12<=len(buf),path.name+" truncated chunk")
        n=struct.unpack(">I",buf[off:off+4])[0]; chunk=buf[off+4:off+8]
        require(off+12+n<=len(buf),path.name+" bad chunk length")
        data=buf[off+8:off+8+n]; crc=struct.unpack(">I",buf[off+8+n:off+12+n])[0]
        require((zlib.crc32(chunk+data)&0xffffffff)==crc,path.name+" bad chunk CRC")
        seen.append(chunk)
        if chunk==b"IHDR":
            require(len(seen)==1 and n==13,path.name+" invalid IHDR")
            w,h,depth,ctype,compression,filtering,interlace=struct.unpack(">IIBBBBB",data)
            require((w,h)==dimensions and depth==8 and ctype in (2,6) and (compression,filtering,interlace)==(0,0,0),path.name+" unexpected QA dimensions/format")
            bpp=4 if ctype==6 else 3
        elif chunk==b"IDAT": stream.append(data)
        elif chunk==b"IEND":
            require(n==0,path.name+" invalid IEND")
            break
        off+=12+n
    require(seen and seen[0]==b"IHDR" and seen.count(b"IHDR")==1 and stream and seen[-1]==b"IEND" and off+12==len(buf),path.name+" PNG roster/trailing bytes")
    dec=zlib.decompressobj(); raw=dec.decompress(b"".join(stream),(w*bpp+1)*h+1)
    require(dec.eof and not dec.unused_data and not dec.unconsumed_tail and len(raw)==(w*bpp+1)*h,path.name+" PNG compressed payload/scanline length")
    stride=w*bpp+1
    require(all(raw[i] in (0,1,2,3,4) for i in range(0,len(raw),stride)),path.name+" PNG filter")
    # Sample leading rows with standard PNG filters, until actual non-uniform
    # RGB is present. This explicitly is not semantic/visual approval.
    prev=bytearray(w*bpp); sample=set()
    for y in range(min(32,h)):
        filtertype=raw[y*stride]; row=bytearray(raw[y*stride+1:(y+1)*stride])
        if filtertype:
            for i in range(len(row)):
                l=row[i-bpp] if i>=bpp else 0; up=prev[i]; ul=prev[i-bpp] if i>=bpp else 0
                if filtertype==1: x=l
                elif filtertype==2: x=up
                elif filtertype==3: x=(l+up)//2
                else:
                    p=l+up-ul; choices=(abs(p-l),abs(p-up),abs(p-ul))
                    x=(l,up,ul)[choices.index(min(choices))]
                row[i]=(row[i]+x)&255
        for i in range(0,len(row),bpp):
            sample.add(bytes(row[i:i+3]))
            if len(sample)>1: break
        if len(sample)>1: break
        prev=row
    require(len(sample)>1 and any(c!=b"\0\0\0" for c in sample),path.name+" uniform/black sampled RGB")
    return {"bytes":len(buf),"sha256":digest(buf),"dimensions":[w,h],"crc_and_decode":True,"nonuniform_rgb_sample":True}

def run(evidence,root):
    threshold=parse((root/"thresholds.json").read_bytes())
    def receipt(name):
        exit_sha=validate_exit(evidence/(name+".exit"))
        wall=(evidence/(name+".wall-seconds")).read_text()
        require(re.fullmatch(r"[0-9]+\n",wall) is not None,name+" malformed wall receipt")
        return {"exit_sha256":exit_sha,"log_sha256":digest((evidence/(name+".log")).read_bytes()),"wall_seconds":int(wall)}
    ci={case:receipt(case) for case in CATALOG}
    builds={label+"-"+side:receipt("build-"+label+"-"+side) for side in SIDES for label in ("timing","attribution")}
    source_pins=check_source_pins(evidence,root)
    images={name:png_receipt(evidence/"ci-renders"/name,dims) for name,dims in
            (("wardrobe.png",(1694,296)),("pose-starts.png",(960,1620)))}
    require(len({x["sha256"] for x in images.values()})==2,"duplicate QA render bytes")
    verify_roster(evidence/"active",TRIALS)
    verify_roster(evidence/"diagnostic",SIDES)
    aa=[read_trial(evidence/"active",s) for s in TRIALS[:4]]
    trials=[]
    for side,stem in zip(SEQUENCE,TRIALS[4:]):
        x=read_trial(evidence/"active",stem);x["side"]=side; trials.append(x)
    diagnostics={side:read_trial(evidence/"diagnostic",side,True) for side in SIDES}
    profiles={x["profile"] for x in aa+trials+list(diagnostics.values())}
    require(len(profiles)==1,"not the same ICC across all native processes")
    comparisons={name:copy_projection(evidence,root/"exact-overlay/compare.py",(name,old,new),trials)
        for name,old,new in (("base-head","base","head"),("base-candidate","base","candidate"),("head-candidate","head","candidate"))}
    def all_side(side): return [t for t in trials if t["side"]==side]
    def median_metric(side,mode,key):
        return med([t["raw"][mode][key] for t in all_side(side)])
    def whole(x):
        q,a=(x["raw"][m] for m in MODES)
        return {"cpu":100*(q["cpuSeconds"]+a["cpuSeconds"])/(q["elapsed"]+a["elapsed"]),
                "memory_median":med(q["footprintBytes"]+a["footprintBytes"]),
                "memory_peak":max(q["footprintBytes"]+a["footprintBytes"])}
    whole_metrics={side:{key:med([whole(t)[key] for t in all_side(side)]) for key in ("cpu","memory_median","memory_peak")} for side in SIDES}
    whole_cpu_reduction=reduction(whole_metrics["base"]["cpu"],whole_metrics["candidate"]["cpu"])
    whole_memory_reduction=reduction(whole_metrics["base"]["memory_median"],whole_metrics["candidate"]["memory_median"])
    aa_noise={mode:[sym_noise(aa[i]["raw"][mode]["cpuPercentOfOneCore"],aa[i+1]["raw"][mode]["cpuPercentOfOneCore"]) for i in (0,2)] for mode in MODES}
    max_noise=max(aa_noise["active"])
    # Predeclared noise and regression acceptance, not a substitute for the user target.
    checks={}
    def gate(k,value,criterion,passed):
        checks[k]={"actual":value,"required":criterion,"passed":bool(passed)}
    gate("same_head_AA_active_noise",max_noise,"<=20%",max_noise<=threshold["AA_pair_max_symmetric_active_cpu_noise_percent"])
    # A/A must itself have comparable work, not just stable total CPU.
    aa_frame_pairs=[]
    for i in (0,2):
        old=aa[i]["raw"]["active"]["completedFrames"];new=aa[i+1]["raw"]["active"]["completedFrames"]
        ok=abs(old-new)<=max(4,.1*old)
        aa_frame_pairs.append([old,new,ok])
    gate("same_head_AA_work",aa_frame_pairs,"each pair original frame tolerance",all(x[2] for x in aa_frame_pairs))
    for name,q in comparisons.items():
        for mode in MODES: gate(name+"-"+mode+"-frame-parity",q[mode]["frames"],"original comparator frameComparable",q[mode]["frameComparable"] is True)
    for mode in MODES:
        q=comparisons["base-candidate"][mode]
        delta=-q["CPU"]["reductionPercent"]
        gate("candidate_"+mode+"_cpu_vs_base_percent",delta,"<=0%",delta<=threshold["candidate_active_and_quiet_cpu_median_vs_base_max_increase_percent"])
    quiet_delta=-comparisons["head-candidate"]["quiet"]["CPU"]["reductionPercent"]
    gate("candidate_quiet_cpu_vs_head_percent",quiet_delta,"<=10%",quiet_delta<=threshold["candidate_quiet_cpu_median_vs_head_max_increase_percent"])
    req=max(threshold["candidate_active_reduction_vs_PR13_min_percent_and_noise"],max_noise)
    benefit=comparisons["head-candidate"]["active"]["CPU"]["reductionPercent"]
    gate("candidate_active_cpu_reduction_vs_head",benefit,f">={req:.8f}% (10% minimum & AA noise)",benefit>=req)
    pair_changes=[]
    for i in range(0,12,3):
        group={x["side"]:x for x in trials[i:i+3]}
        before=group["head"]["raw"]["active"]["cpuPercentOfOneCore"];after=group["candidate"]["raw"]["active"]["cpuPercentOfOneCore"]
        pair_changes.append(pct_change(before,after))
    gate("head_candidate_pairs_improved",sum(x<0 for x in pair_changes),">=3/4",sum(x<0 for x in pair_changes)>=threshold["minimum_improved_head_candidate_pairs"])
    gate("head_candidate_pair_max_slowdown",pair_changes,"each <=10%",all(x<=threshold["max_any_head_candidate_pair_active_slowdown_percent"] for x in pair_changes))
    for pair in ("base-candidate","head-candidate"):
        for mode in MODES:
            for metric in ("memoryMedianBytes","memoryPeakBytes"):
                val=-comparisons[pair][mode][metric]["reductionPercent"]
                gate(pair+"-"+mode+"-"+metric,val,"<=1% increase",val<=threshold["max_candidate_memory_median_or_peak_increase_percent_vs_base_and_head"])
    attribution={side:stage_diag(side,x) for side,x in diagnostics.items()}
    regression=all(x["passed"] for x in checks.values())
    target_cpu=whole_cpu_reduction>=threshold["user_whole_application_cpu_reduction_percent"]
    target_mem=whole_memory_reduction>=threshold["user_whole_application_median_footprint_reduction_percent"]
    # Both target flags are distinct from the candidate's no-regression gate.
    report={"scope":"real uninstrumented process, exact 24s quiet+24s active and same primary ICC; WindowServer excluded",
            "exact_profile_sha256":profiles.pop(),"raw_custody":[{k:v for k,v in t.items() if k not in ("raw","trace")} for t in aa+trials+list(diagnostics.values())],
            "ci_exit_pins":ci,"actual_build_receipts":builds,"compiled_source_rosters":source_pins,"raw_CI_render_receipts":images,"thresholds_sha256":digest((root/"thresholds.json").read_bytes()),
            "AA_noise_and_work":aa_noise,"raw_pair_comparisons":comparisons,"regression_checks":checks,
            "attribution_DIAGNOSTIC_ONLY":attribution,"regression_gate_passed":regression,
            "whole_application_uninstrumented_medians":whole_metrics,
            "user_20_percent_objectives":{"baseline":"trunk exact 7dd710b6a9f49dc1c242ba08450a4ef81103c83d",
                "CPU_reduction_percent":whole_cpu_reduction,"CPU_passed":target_cpu,
                "median_footprint_reduction_percent":whole_memory_reduction,"memory_passed":target_mem,
                "both_passed":target_cpu and target_mem,
                "goal_met_with_all_regression_checks":regression and target_cpu and target_mem,
                "note":"same two-phase process sample; no inference of daily workload or total system load"},
            "decision":"HOLD_REGRESSION" if not regression else ("GO_FOR_INDEPENDENT_REVIEW_NO_AUTO_MERGE" if target_cpu and target_mem else "STAGED_IMPROVEMENT_ONLY_USER_TARGET_UNMET_NO_AUTO_MERGE")}
    return report

def main(argv):
    evidence,root=map(Path,argv[1:3])
    try:
        report=run(evidence,root)
        (evidence/"final-comparison.json").write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
        print(json.dumps(report,indent=2,sort_keys=True))
        return 0 if report["regression_gate_passed"] else 3
    except Exception as e:
        result={"decision":"HOLD_INVALID_OR_INCOMPLETE_NATIVE_EVIDENCE","error":str(e),"regression_gate_passed":False,"user_20_percent_objectives":"UNVERIFIED"}
        (evidence/"comparison-failure.json").write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
        print(json.dumps(result,indent=2,sort_keys=True),file=sys.stderr)
        return 4
if __name__=="__main__": sys.exit(main(sys.argv))
