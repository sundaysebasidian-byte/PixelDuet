#!/usr/bin/env python3
"""Exact same-product official build-artifact projection; no execution."""
from pathlib import Path
import argparse,hashlib,io,json,os,subprocess,zipfile,stat,sys
PARENT="09f3a1718101869be042feee76583b16e842b733";TREE="e9d96329f027423097f9ded52701fc63a56c1ada"
BRANCH="refs/heads/qa/pixelduet-rc1-runtime-owner-v3-1230";PREFIX=".qa/pixelduet-rc1-runtime/";WORKFLOW=".github/workflows/pixelduet-rc1-runtime-proof.yml"
def need(v,m):
    if not v: raise ValueError(m)
def sha(b):return hashlib.sha256(b).hexdigest()
def jload(b):
    def uniq(x):
        d={}
        for k,v in x:
            need(k not in d,"duplicate JSON key");d[k]=v
        return d
    return json.loads(b.decode("utf-8-sig"),object_pairs_hook=uniq,parse_constant=lambda x: (_ for _ in ()).throw(ValueError("nonfinite JSON")))
def regular(p):
    return not p.is_symlink() and not getattr(p,"is_junction",lambda:False)()
def raw(p,pin):
    need(p.is_file() and regular(p),"not a regular file")
    need(p.stat().st_size==pin["bytes"],"file size differs")
    b=p.read_bytes();need(sha(b)==pin["sha256"],"file SHA differs");return b
def inside(p,root):return p.resolve().is_relative_to(root.resolve())
def git(repo,*args):return subprocess.check_output(["git","-C",str(repo),*args])
def tree(repo,rev):
    rows={}
    for row in git(repo,"ls-tree","-rz","--full-tree",rev).split(b"\0"):
        if not row:continue
        info,path=row.split(b"\t",1);mode,typ,obj=info.decode().split();path=path.decode("utf-8")
        need(typ=="blob" and mode in ("100644","100755") and path not in rows,"bad tree leaf")
        rows[path]=(mode,obj)
    return rows
def roster(root,pins):
    need(root.is_dir() and regular(root),"artifact root");got={}
    for p in root.rglob("*"):
        need(regular(p) and inside(p,root),"artifact path escape")
        if p.is_file():got[p.relative_to(root).as_posix()]=p
        else:need(p.is_dir(),"artifact nonregular")
    need(set(got)==set(pins),"official artifact member names")
    return {k:raw(got[k],pins[k]) for k in pins}
def executable(data,spec,label):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        rows=z.infolist();names=[x.filename for x in rows]
        need(names==spec["innerNames"] and len(set(names))==len(rows),"distribution exact unique names")
        for i in rows:need(not i.is_dir() and not stat.S_ISLNK(i.external_attr>>16) and i.file_size<=8*1024*1024,"bad ZIP member")
        need(z.testzip() is None,"distribution CRC");contents={n:z.read(n) for n in names}
    exe=contents.pop("PixelDuet.exe");need(len(exe)==spec["exeBytes"] and sha(exe)==spec["exeSHA256"] and exe[:2]==b"MZ","exact expected Windows exe")
    pe=int.from_bytes(exe[0x3c:0x40],"little");need(exe[pe:pe+4]==b"PE\0\0" and exe[pe+4:pe+6]==b"\x64\x86","Windows x64 PE")
    emb={}
    for k,e in spec["embedded"].items():
        q=exe[e["offset"]:e["offset"]+e["bytes"]];need(sha(q)==e["sha256"] and len(q)==e["bytes"] and exe.count(q)==1,"exact unique embedded materials");emb[k]=q
    return exe,contents,emb
def prove(args):
    own=not args.closed_fixture
    manifest=jload((Path(__file__).resolve().parent/"expected-inputs.json").read_bytes());contract=(Path(__file__).resolve().parent/"contract.json").read_bytes()
    need(sha(contract)==manifest["contractSHA256"],"exact preregistration bytes")
    r=args.checkout.resolve();head=git(r,"rev-parse","HEAD").decode().strip()
    base=tree(r,PARENT);need(len(base)==89 and git(r,"rev-parse",PARENT+"^{tree}").decode().strip()==TREE,"exact candidate product git tree")
    if own:
        need(os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_OS")=="Windows" and os.environ.get("RUNNER_ARCH")=="X64" and os.environ.get("GITHUB_REPOSITORY")=="sundaysebasidian-byte/PixelDuet" and os.environ.get("GITHUB_REF")==BRANCH and os.environ.get("GITHUB_RUN_ATTEMPT")=="1" and os.environ.get("GITHUB_SHA")==head,"official fresh runner identity")
        need(git(r,"rev-parse","HEAD^").decode().strip()==PARENT,"exact one product parent")
        current=tree(r,head);overlay={k:v for k,v in current.items() if k.startswith(PREFIX) or k==WORKFLOW}
        need({k:v for k,v in current.items() if k not in overlay}==base,"product tree changed")
        want={PREFIX+x for x in manifest["qaNames"]}|{WORKFLOW};need(set(overlay)==want,"exact QA-only overlay paths")
        for name in manifest["qaNames"]:
            need((Path(__file__).resolve().parent/name).read_bytes()==git(r,"show",head+":"+PREFIX+name),"Git-object QA materialization mismatch")
        temp=Path(os.environ["RUNNER_TEMP"]).resolve();need(all(inside(x,temp) for x in (args.stable,args.preview,args.output)),"not fresh runner temp inputs")
    else:need(head==PARENT,"closed fixture exact product HEAD")
    inputs={}
    for label,root in (("stable",args.stable),("preview",args.preview)):
        spec=manifest[label];contents=roster(root,spec["members"]);scope=jload(contents["scope.json"])
        need(scope["source"]==PARENT and scope["tree"]==TREE and scope["productLeaves"]==89 and scope["run"]==spec["run"] and scope["attempt"]==1,"actual source/run lineage")
        term=jload(contents["terminal.json"]);need(term["Status"]==spec["originalTerminal"],"original actual terminal identity")
        ex,other,materials=executable(contents[label+"/dist/Pixel-Duet-Windows-x64.zip"],spec,label)
        pins=contents["raw-source-pins.json"];need(len(jload(pins))==89 and set(jload(pins))==set(base),"official source leaf roster")
        inputs[label]=(ex,other,materials,pins)
    a,b=inputs["stable"],inputs["preview"];need(a[1]==b[1] and a[2]==b[2] and a[3]==b[3],"same source/content, non-exe payload or embedded materials drift")
    out=args.output;need(not out.exists(),"fresh input projection root");out.mkdir(parents=True)
    for label,contents in inputs.items():
        q=out/label;q.mkdir();p=q/"PixelDuet.exe";p.write_bytes(contents[0]);need(sha(p.read_bytes())==manifest[label]["exeSHA256"],"exact exe readback")
    for name,data in a[2].items():
        (out/name).write_bytes(data);need(sha((out/name).read_bytes())==manifest["stable"]["embedded"][name]["sha256"],"embedded readback")
    bind={"schema":"pixelduet-rc1-actual-input-projection-v1" if own else "pixelduet-rc1-closed-byte-fixture-NON_NATIVE","source":PARENT,"tree":TREE,"productLeaves":89,"checkout":head,
          "baselineSHA256":manifest["stable"]["exeSHA256"],"previewSHA256":manifest["preview"]["exeSHA256"],"stableOriginalTerminal":manifest["stable"]["originalTerminal"],"previewOriginalTerminal":manifest["preview"]["originalTerminal"],
          "stableRun":manifest["stable"]["run"],"previewRun":manifest["preview"]["run"],"stableArtifact":manifest["stable"]["artifact"],"previewArtifact":manifest["preview"]["artifact"],
          "allOfficialMembersExact":True,"rawSourcePinsByteIdentical":True,"sourcePinsSHA256":sha(a[3]),"sameNonExeMembers":True,
          "embedded":{k:{"sha256":sha(v),"bytes":len(v)} for k,v in a[2].items()},"baseline":str((out/"stable/PixelDuet.exe").resolve()),"preview":str((out/"preview/PixelDuet.exe").resolve()),
          "materialRoot":str(out.resolve()),"contractSHA256":sha(contract),"noBuild":True,"noLaunch":True,"productionApproval":False}
    (out/"input-binding.json").write_text(json.dumps(bind,indent=2)+"\n",encoding="utf-8");return bind
def main():
    p=argparse.ArgumentParser()
    p.add_argument("--checkout",type=Path,required=True);p.add_argument("--stable",type=Path,required=True);p.add_argument("--preview",type=Path,required=True);p.add_argument("--output",type=Path,required=True);p.add_argument("--closed-fixture",action="store_true")
    print(json.dumps(prove(p.parse_args()),indent=2))
if __name__=="__main__":main()
