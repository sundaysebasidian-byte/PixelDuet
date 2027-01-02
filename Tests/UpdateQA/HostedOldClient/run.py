#!/usr/bin/env python3
"""One real native OTA witness for the existing public enrolled Mac channel, never publish/sign."""
import hashlib, json, os, pathlib, plistlib, re, shutil, stat, subprocess, sys, tempfile, time, zipfile
from xml.etree import ElementTree as ET
P = pathlib.Path
BID = "com.sebasidian.pixelduet"
ANCHOR = "fe33c3484f3024b4c435db185977de72dec39d7338c55860e3b88a56ab32b8cd"
BASE = "https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/"
RAW = "https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/"
FEED = RAW + "trunk/updates/local-appcast.xml"
ASSETS = {
    "old": ("0.1.9", "10", 1332833, "8951b21894e1a0189d1fe1b8c8f3c0bc0e67e27034ab9cc980c6322923fea080",
            RAW+"8e9ac3329950fa3797116184d2f5a5693744862c/updates/local-appcast.xml",
            "1df08d3a2f30c3e31b132bc68f61fd45d9865e3e"),
    "new": ("0.1.10", "11", 1264235, "1842d768e086a6ae68158b07acc06c0e6cef6c4a11bab6765eb3cdf8f999c23a",
            FEED, "c6489e70fa60ca8e9b62b66fa8e9257209f13727")
}
PREFS = {"PixelDuet.behavior": "quiet", "PixelDuet.outfit.orange": "rail",
         "PixelDuet.outfit.cat": "aviator", "pixelDuet.automaticUpdateChecks": True}
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
READY_MAX = 100
OTA_MAX = 150
def require(x, msg):
    if not x: raise RuntimeError(msg)
def digest(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def gitblob(path):
    raw = path.read_bytes()
    return hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest()
def run(cmd, **kw):
    return subprocess.run([str(x) for x in cmd], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=kw.pop("timeout",60), **kw)
def outjson(path, x): path.write_text(json.dumps(x, sort_keys=True, indent=2)+"\n")
def receipt(name, x):
    outjson(EV/(name+".json"), x)
    print("PIXEL_DUET_OTA "+name+" "+json.dumps(x,sort_keys=True),flush=True)
def http(url, out, limit, expected_sha=None, size=None):
    p=run(["/usr/bin/curl","--fail","--silent","--show-error","--location","--max-redirs","5",
           "--proto","=https","--proto-redir","=https","--max-time","45","--max-filesize",str(limit),
           "--output",out,"--write-out","%{http_code} %{size_download}",url],timeout=50)
    require(p.stdout.decode().split()[0]=="200", "public HTTP not 200")
    actual=out.stat().st_size
    require(0<actual<=limit and (size is None or size==actual),"public size mismatch")
    h=digest(out)
    require(expected_sha is None or h==expected_sha,"public digest mismatch")
    return {"status":200,"url":url,"bytes":actual,"sha256":h,"anonymous":True}
def feed_info(p, ver, build, archive_size):
    raw=p.read_bytes()
    mark=b"<!-- sparkle-signatures:\n"
    require(raw.count(mark)==1,"feed signature boundary")
    content, sig=raw.rsplit(mark,1)
    root=ET.fromstring(content)
    entries=root.findall("./channel/item")
    require(len(entries)==1,"exact single-item feed")
    item=entries[0]; enc=item.find("enclosure")
    require(enc is not None and item.findtext(SPARKLE+"version")==build and
            item.findtext(SPARKLE+"shortVersionString")==ver and enc.attrib.get("length")==str(archive_size)
            and enc.attrib.get("url")==BASE+"v"+ver+"/Pixel-Duet-local-macOS.zip"
            and enc.attrib.get(SPARKLE+"installationType")=="application","unexpected feed metadata")
    require(re.fullmatch(rb"edSignature: [A-Za-z0-9+/=]+\nlength: "+str(len(content)).encode()+rb"\n-->\n?",sig) is not None,"feed framing")
def archive_safe(p):
    with zipfile.ZipFile(p) as z:
        require(z.testzip() is None,"archive CRC failure")
        require(len(z.infolist())<2000 and sum(q.file_size for q in z.infolist())<100_000_000,"archive bounds")
        seen=set()
        for q in z.infolist():
            n=pathlib.PurePosixPath(q.filename)
            require(not n.is_absolute() and ".." not in n.parts and "\\" not in q.filename and q.filename not in seen,"archive unsafe name")
            seen.add(q.filename)
            typ=(q.external_attr>>16)&0o170000
            if typ==stat.S_IFLNK:
                target=z.read(q).decode("utf-8")
                require(not target.startswith("/"), "absolute symlink")
                pending=list(n.parent.parts)
                for part in pathlib.PurePosixPath(target).parts:
                    if part=="..":
                        require(len(pending)>1,"escaping archive symlink")
                        pending.pop()
                    elif part not in (".",""): pending.append(part)
                require(pending and pending[0]==n.parts[0],"archive symlink outside top")
def manifest(app):
    require(app.is_dir() and not app.is_symlink(),"invalid app path")
    rows={}
    for p in sorted(app.rglob("*")):
        row=p.relative_to(app).as_posix(); s=p.lstat()
        if p.is_symlink():
            require(p.resolve().is_relative_to(app.resolve()),"bundle symlink outside owned app")
            rows[row]={"kind":"symlink","target":os.readlink(p)}
        elif p.is_file():
            rows[row]={"kind":"file","bytes":s.st_size,"sha256":digest(p),"mode":stat.S_IMODE(s.st_mode)}
        elif not p.is_dir(): raise RuntimeError("unexpected bundle type")
    require("Contents/MacOS/PixelDuet" in rows and "Contents/Info.plist" in rows,"app bundle incomplete")
    return rows
def verify_bundle(app, version, build):
    p=app/"Contents/Info.plist"; info=plistlib.loads(p.read_bytes())
    import base64
    expected={"CFBundleIdentifier":BID,"CFBundleShortVersionString":version,"CFBundleVersion":build,
              "PixelUpdateLocalChannel":True,"SUFeedURL":FEED,"SURequireSignedFeed":True,
              "SUVerifyUpdateBeforeExtraction":True,"SUAllowsAutomaticUpdates":False,
              "SUAutomaticallyUpdate":False,"SUEnableAutomaticChecks":False,"SUEnableSystemProfiling":False,
              "SUSignedFeedFailureExpirationInterval":0}
    require(all(type(info.get(k))==type(v) and info.get(k)==v for k,v in expected.items()),"unexpected enrolled bundle identity")
    require("PixelUpdateTeamIdentifier" not in info and hashlib.sha256(base64.b64decode(info["SUPublicEDKey"],validate=True)).hexdigest()==ANCHOR,"original enrollment anchor mismatch")
    run(["/usr/bin/codesign","--verify","--deep","--strict","-R",'=identifier "'+BID+'"',app])
    signature=run(["/usr/bin/codesign","-d","--verbose=4",app]).stderr.decode()
    require("Signature=adhoc" in signature,"enrolled ad-hoc signature not verified")
    require(run(["/usr/bin/lipo","-archs",app/"Contents/MacOS/PixelDuet"]).stdout.decode().strip()=="arm64","expected arm64 package")
    return {"version":version,"build":build,"identifier":BID,"adhoc":True,"publicAnchorSHA256":ANCHOR,"arm64":True,
            "cdhash":re.search(r"^CDHash=([a-f0-9]+)$",signature,re.M).group(1)}
def tree_sha(rows): return hashlib.sha256(json.dumps(rows,sort_keys=True,separators=(",",":")).encode()).hexdigest()
def native(command,*args,allow=False):
    p=subprocess.run([str(PROBE),command,str(INSTALLED),*map(str,args)],capture_output=True,timeout=12)
    try: result=json.loads(p.stdout)
    except Exception: raise RuntimeError("native scalar probe unavailable ("+str(p.returncode)+")")
    if p.returncode and not allow:
        receipt("native-failure",{"operation":command,"exit":p.returncode,"result":result})
        raise RuntimeError("native probe failure: "+str(p.returncode))
    return result,p.returncode
def apps():
    a=native("list")[0]["apps"]
    require(all(q["owned"] for q in a) and len(a)<=1,"foreign/duplicate product process")
    return a
def wait_app(timeout=35):
    due=time.monotonic()+timeout
    while time.monotonic()<due:
        a=apps()
        if a and a[0]["finished"]: return a[0]["pid"]
        time.sleep(.25)
    raise RuntimeError("owned old/rollback app launch timed out")
def prefs():
    p=run(["/usr/bin/defaults","export",BID,"-"])
    x=plistlib.loads(p.stdout)
    selected={k:x.get(k) for k in PREFS}
    require(all(type(selected[k]) is type(v) and selected[k]==v for k,v in PREFS.items()),"synthetic preferences changed")
    return selected
def current():
    try: return plistlib.loads((INSTALLED/"Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    except (FileNotFoundError,plistlib.InvalidFileException,KeyError): return None
def stop_owned(force=False):
    a=apps()
    if not a:return True
    pid=a[0]["pid"]; native("quit",pid,allow=True)
    for _ in range(40):
        if not apps():return True
        time.sleep(.25)
    if force:
        a=apps()
        if a and a[0]["pid"]==pid: native("force-quit",pid,allow=True)
        for _ in range(20):
            if not apps():return True
            time.sleep(.25)
    return not apps()
def preflight():
    require(not apps(),"product already running")
    p=subprocess.run(["/usr/bin/defaults","export",BID,"-"],capture_output=True,timeout=10)
    if p.returncode==0: require(plistlib.loads(p.stdout)=={},"pre-existing nonempty preferences")
    else: require(b"does not exist" in p.stderr or b"not found" in p.stderr,"cannot prove no existing preferences")
    for p in [P.home()/"Library/Application Support"/BID, P.home()/"Library/Caches"/BID,
              P.home()/"Library/Application Support/Pixel Duet"]:
        require(not p.is_symlink() and (not p.exists() or (p.is_dir() and not any(p.iterdir()))),"preexisting application data")
    return True
def launch():
    run(["/usr/bin/open","-n",INSTALLED])
    return wait_app()
def put_old_archive(oldzip, directory):
    directory.mkdir()
    run(["/usr/bin/ditto","-x","-k",oldzip,directory])
    app=directory/"Pixel Duet.app"
    require(app.is_dir(),"no extracted app")
    return app
def main():
    global PREF_OWNED
    PREF_OWNED=preflight()
    meta={}
    for label,(version,build,size,sha,furl,blob) in ASSETS.items():
        z=FIX/(label+".zip"); f=FIX/(label+".xml")
        meta[label]={"archive":http(BASE+"v"+version+"/Pixel-Duet-local-macOS.zip",z,2_000_000,sha,size),
                     "feed":http(furl,f,300_000)}
        require(gitblob(f)==blob,"signed feed exact Git blob changed")
        feed_info(f,version,build,size);archive_safe(z)
        where=FIX/("installed" if label=="old" else "expected-new")
        app=put_old_archive(z,where)
        meta[label]["bundle"]=verify_bundle(app,version,build)
        p=native("verify",app/"Contents/Info.plist",f,z)[0]
        meta[label]["signature"]=p
        rows=manifest(app);outjson(EV/(label+"-manifest.json"),rows)
        meta[label]["manifest"]={"members":len(rows),"sha256":tree_sha(rows)}
    receipt("public-original-inputs",meta)
    oldrows=json.loads((EV/"old-manifest.json").read_text());newrows=json.loads((EV/"new-manifest.json").read_text())
    # Only test synthetic domain after proving it had no existing data, and use real auto-check, not menu-triggered discovery.
    for k,v in PREFS.items():
        typ, val=("-bool","true") if type(v) is bool else ("-string",v)
        run(["/usr/bin/defaults","write",BID,k,typ,val])
    initial=prefs(); started=time.monotonic(); oldpid=launch()
    receipt("old-actual-launch",{"pid":oldpid,"version":current(),"owned":True,"syntheticPreferences":initial})
    require(current()=="0.1.9" and manifest(INSTALLED)==oldrows,"old bytes changed before update")
    deadline=time.monotonic()+READY_MAX
    ready=None; observations=[]
    while time.monotonic()<deadline:
        x,rc=native("observe",oldpid,allow=True)
        if rc: receipt("observe-failure",{"exit":rc,"result":x});raise RuntimeError("native AX observation unavailable")
        if not observations or {k:x[k] for k in ("ownedNotice","matches")}!={k:observations[-1][k] for k in ("ownedNotice","matches")}:
            observations.append(x)
        if x["ownedNotice"]==1 and x["matches"]==1:
            ready=x;break
        require(x["ownedNotice"]<=1 and x["matches"]<=1,"ambiguous native notice")
        time.sleep(.65)
    receipt("auto-discovery",{"observations":observations,"ready":ready,"elapsedSeconds":round(time.monotonic()-started,3),
                               "manualCheckDispatched":False})
    require(ready is not None,"public old-client automatic discovery did not show exact update notice")
    require(current()=="0.1.9" and manifest(INSTALLED)==oldrows and apps()==[{"pid":oldpid,"owned":True,"finished":True}],
            "original old app should still be running unchanged before explicit consent")
    shot=EV/"owned-ready-panel.png"
    wid=ready["windowIds"][0]
    screen=subprocess.run(["/usr/sbin/screencapture","-x","-l",str(wid),str(shot)],capture_output=True,timeout=8)
    receipt("owned-ready-panel",{"captureExit":screen.returncode,
              "captured":shot.is_file() and shot.stat().st_size>1000,"ownedWindowID":wid})
    before=time.monotonic()
    press,rc=native("press",oldpid,allow=True)
    receipt("explicit-install",{"exit":rc,"result":press})
    require(rc==0 and press.get("matches")==1 and press.get("dispatched") is True and press.get("axResult") in (0,-25204),"exact single install dispatch failed")
    # Never launch or manipulate bundle while waiting for user-consented automatic Sparkle replacement/relaunch.
    deadline=time.monotonic()+OTA_MAX; state=[]; newpid=None
    while time.monotonic()<deadline:
        a=apps(); version=current()
        fact={"apps":a,"installedVersion":version}
        if not state or state[-1]!=fact: state.append(fact)
        if version=="0.1.10" and a and a[0]["pid"]!=oldpid and a[0]["finished"]:
            newpid=a[0]["pid"];break
        time.sleep(.6)
    receipt("automatic-replacement-relaunch",{"oldPID":oldpid,"newPID":newpid,"elapsedSeconds":round(time.monotonic()-before,3),
                                               "manuallyRelaunched":False,"states":state})
    require(newpid is not None,"automatic update/relaunch not witnessed")
    newidentity=verify_bundle(INSTALLED,"0.1.10","11")
    require(manifest(INSTALLED)==newrows,"installed new original package member mismatch")
    require(prefs()==initial,"synthetic user state changed")
    receipt("installed-exact",{"newPID":newpid,"oldRetired":True,"manifestSHA256":tree_sha(newrows),"members":len(newrows),
                               "bundle":newidentity,"syntheticPreferences":prefs()})
    # Explicit recovery to original prior bundle in the disposable owned path, not a downgrade allowed by update feed.
    require(stop_owned(),"normal updated process failed to terminate")
    recovery=put_old_archive(FIX/"old.zip",FIX/"recovery")
    require(manifest(recovery)==oldrows,"recovery original version bytes differ")
    INSTALLED.rename(FIX/"retained-new.app")
    recovery.rename(INSTALLED)
    require(manifest(INSTALLED)==oldrows,"installed recovery bytes differ")
    recovery_id=verify_bundle(INSTALLED,"0.1.9","10")
    rollbackpid=launch()
    require(prefs()==initial and current()=="0.1.9","recovery state mismatch")
    receipt("explicit-recovery",{"version":"0.1.9","pid":rollbackpid,"previousPID":newpid,
                                 "manifestSHA256":tree_sha(oldrows),"members":len(oldrows),"bundle":recovery_id,
                                 "nativeRelaunch":True,"syntheticPreferences":prefs(),"automaticDowngrade":False})
    require(stop_owned(),"normal recovery process failed to terminate")
    receipt("final",{"accepted":True,"automaticDiscovery":True,"oneExplicitInstall":True,"automaticReplacementRelaunch":True,
                     "newOriginalPackageExact":True,"syntheticDataRetained":True,"explicitRecoveryExact":True,
                     "channel":"enrolled Mac ad-hoc + signed feed; not notarized Developer ID or generic preview"})
if __name__=="__main__":
    env=os.environ
    require(env.get("GITHUB_ACTIONS")=="true" and env.get("RUNNER_ENVIRONMENT")=="github-hosted" and
            env.get("GITHUB_REPOSITORY_ID")=="1482432008" and env.get("GITHUB_RUN_ATTEMPT")=="1" and os.uname().machine=="arm64","disposable original public repository runner only")
    EV=P(sys.argv[1]).resolve();require(EV.parent==P(env["RUNNER_TEMP"]).resolve(),"evidence path not owned");EV.mkdir()
    FIX=P(tempfile.mkdtemp(prefix="duet-019-0110.",dir=env["RUNNER_TEMP"])).resolve()
    INSTALLED=FIX/"installed/Pixel Duet.app";PROBE=FIX/"owned-native"
    PREF_OWNED=False
    ok=False;cleanup=False
    try:
        build=run(["/usr/bin/swiftc",P(__file__).with_name("owned-native.swift"),"-o",PROBE],timeout=90)
        receipt("native-probe-built",{"exit":0})
        main();ok=True
    except Exception as exc:
        # Only categorical controlled synthetic evidence; never leak network/host or arbitrary error body.
        category=str(exc) if isinstance(exc,RuntimeError) else type(exc).__name__
        receipt("hold",{"accepted":False,"reason":category[:300]})
        if isinstance(exc,subprocess.CalledProcessError):
            receipt("subprocess-failure",{"exit":exc.returncode,"program":P(str(exc.cmd[0])).name,
                                          "stderrTail":exc.stderr.decode(errors="replace")[-1500:] if isinstance(exc.stderr,bytes) else ""})
        raise
    finally:
        stopped=stop_owned(force=True) if PROBE.exists() and PREF_OWNED else True
        if PREF_OWNED:
            p=subprocess.run(["/usr/bin/defaults","delete",BID],capture_output=True,timeout=10)
            after=subprocess.run(["/usr/bin/defaults","export",BID,"-"],capture_output=True,timeout=10)
            clean_domain=(after.returncode!=0 and (b"does not exist" in after.stderr or b"not found" in after.stderr)) or (after.returncode==0 and plistlib.loads(after.stdout)=={})
        else:clean_domain=True
        receipt("cleanup",{"ownedProcessesRetired":stopped,"syntheticDomainRetired":clean_domain,
                           "otherAppsOrSystemPolicyChanged":False,"fixtureOnly":True})
        # Do not remove potentially live paths if termination failed. Runner retires scoped fixture.
        if stopped:shutil.rmtree(FIX)
        require(stopped and clean_domain,"owned fixture cleanup not verified")
