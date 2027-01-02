"""Future hosted receipt reduction; this module never launches an app or network."""
import argparse
import json
from pathlib import Path
import re

OLD_EXE="d173de1fdde6a6c56e4e50e0adce43646e6fed24482ba8029c8a6edcbf23007c"
NEW_EXE="65c0e7f9cc68c0a2bb5238599f48088762eb5810ecd24dd02c72e9ca6a39dcd0"
OLD_ZIP="8f7d9ec554cb6b8c332cf4a4202d40063209e54001dbef59a07658b7e59f9c53"
NEW_ZIP="19cb11768e77fb2878f27340d5a93bf7c197c4f5c46934d7cc6999b7bf4719cf"
FEED="9a518b765e21e0bbb62c6eefab0ffa975e1d73813ed8acff9c96143c6535d424"
STAGES=("inputs","old-shell","old-shell-image","preupdate-absence",
        "menu-owned","weekly-menu-attempt","weekly-menu","public-staged-before-consent",
        "consent-attempt","consent","upgraded-image","upgrade","recovery-shell",
        "current-shell","current-shell-image","fresh-defaults","terminal","cleanup")

def need(ok, reason):
    if not ok:
        raise ValueError(reason)

def uint(v):
    return type(v) is int and v > 0

def hash64(v):
    return isinstance(v,str) and re.fullmatch("[0-9a-f]{64}",v) is not None

def image(proof,pid,digest,size):
    need(proof.get("Passed") is True and proof.get("Stage") == "complete"
         and proof.get("PID") == pid and proof.get("ExpectedSHA256") == proof.get("ObservedSHA256") == digest
         and proof.get("ExpectedBytes") == proof.get("ObservedBytes") == size
         and isinstance(proof.get("ExpectedFileID"),str) and proof["ExpectedFileID"]
         and proof.get("ExpectedFileID") == proof.get("ObservedFileID")
         and isinstance(proof.get("ExpectedFinalPath"),str) and proof["ExpectedFinalPath"]
         and proof["ExpectedFinalPath"].casefold() == str(proof.get("ObservedFinalPath")).casefold(),
         "held process-image proof mismatch")

def shell(stage,digest,version):
    need(stage.get("wrapperExit") == 0 and uint(stage.get("wrapperPID")) and uint(stage.get("pid"))
         and stage["wrapperPID"] != stage["pid"] and stage.get("exeSHA256") == digest
         and stage.get("oldOrNewVersion") == version and stage.get("profileWasAbsent") is True
         and stage.get("actualReady") is True,"original install.cmd stage incomplete")
    links=stage.get("shortcuts")
    need(isinstance(links,list) and len(links)==2 and all(isinstance(x,dict) for x in links),
         "two actual shortcuts required")
    need(len({x.get("Name") for x in links})==2 and all(hash64(x.get("SHA256"))
         and isinstance(x.get("Target"),str) and x["Target"].lower().endswith("\\pixelduet.exe")
         and x.get("WorkingDirectory", "").lower() == x["Target"].rsplit("\\",1)[0].lower()
         for x in links) and links[0]["Target"].casefold()==links[1]["Target"].casefold(),
         "shortcut target/working directory mismatch")

def reduce_receipts(r, expected_commit):
    need(set(r)==set(STAGES),"missing or extra stage receipt")
    x=r["inputs"]
    need(re.fullmatch("[0-9a-f]{40}",expected_commit) is not None and x.get("checkout")==expected_commit
         and x.get("hostedOnly") is True and x.get("actualRunner")=="Windows"
         and [x.get(k) for k in ("oldZIP","newZIP","oldEXE","newEXE")]==[OLD_ZIP,NEW_ZIP,OLD_EXE,NEW_EXE],
         "exact original hosted input mismatch")
    old=r["old-shell"];shell(old,OLD_EXE,"0.1.1")
    oldpid=old["pid"];image(r["old-shell-image"],oldpid,OLD_EXE,7402496)
    x=r["preupdate-absence"]
    need(x.get("pid")==oldpid and all(x.get(k) is True for k in ("pendingAbsent","feedAbsent","helperAbsent","lastCheckAbsent")),
         "product update stage was not proven absent before UI")
    m=r["menu-owned"]
    need(m.get("pid")==m.get("popupOwner")==oldpid and m.get("class")=="#32768" and uint(m.get("hwnd")),
         "exact actual owned popup evidence missing")
    for stage,purpose in (("weekly-menu","actual opt-in weekly check"),("consent","actual owned install and restart confirmation")):
        a,b=r[stage+"-attempt"],r[stage]
        need(all(a.get(k)==b.get(k) for k in ("pid","attempts","purpose","label","automationID"))
             and a.get("pid")==oldpid and type(a.get("attempts")) is int and a["attempts"]==1
             and a.get("purpose")==purpose and type(b.get("invokeReturned")) is bool,
             "owned single UI action mismatch: "+stage)
    need(r["weekly-menu"].get("label") in {"Check weekly","每周检查更新"}
         and r["consent"].get("automationID")=="6", "wrong actual update UI actions")
    s=r["public-staged-before-consent"]
    need(s.get("pid")==s.get("dialogOwner")==oldpid and uint(s.get("dialogHWND")) and type(s.get("dialogScreenshot")) is bool and s.get("message") in {"Version 0.1.2 is ready. Install and restart?","0.1.2 版已准备好，安装并重启？"}
         and s.get("pendingSHA256")==NEW_EXE and s.get("pendingBytes")==7408128 and s.get("feedSHA256")==FEED
         and hash64(s.get("preferencesSHA256"))
         and all(s.get(k) is True for k in ("actualLastCheck","helperAbsent","automatic","preConsentOldStillRunning","noSeededUpdateFiles")),
         "real public product stage missing/mismatched")
    u=r["upgrade"];newpid=u.get("newPID")
    need(u.get("oldPID")==oldpid and uint(newpid) and newpid!=oldpid and u.get("oldExit")==u.get("newExit")==0
         and u.get("installedSHA256")==NEW_EXE and u.get("previousSHA256")==OLD_EXE
         and u.get("oldPreConsentPrefsSHA256")==s["preferencesSHA256"]
         and u.get("newReadyPrefsSHA256")==u.get("newPrefsSHA256")==s["preferencesSHA256"]
         and all(u.get(k) is True for k in ("automatic","helperRetired","pendingRetired","journalRetired")),
         "real update/relaunch/preferences/retirement mismatch")
    image(r["upgraded-image"],newpid,NEW_EXE,7408128)
    q=r["recovery-shell"]
    need(q.get("wrapperExit")==0 and uint(q.get("wrapperPID")) and q.get("restoredSHA256")==OLD_EXE
         and q.get("preferencesSHA256")==u["newPrefsSHA256"] and q.get("simulatedInterruptedJournal") is True
         and q.get("journalRetired") is True, "original recover.cmd wrapper mismatch")
    cur=r["current-shell"];shell(cur,NEW_EXE,"0.1.2")
    need(cur["pid"] not in {oldpid,newpid} and cur["shortcuts"][0]["Target"].casefold()!=old["shortcuts"][0]["Target"].casefold(),
         "fresh current profile/process not distinct")
    image(r["current-shell-image"],cur["pid"],NEW_EXE,7408128)
    f=r["fresh-defaults"]
    need(f.get("pid")==cur["pid"] and f.get("automatic") is False and f.get("reduce") is False and f.get("position") is True and f.get("behavior")==0
         and f.get("outfits")==[0,0] and hash64(f.get("preferencesSHA256")), "fresh ordinary preferences mismatch")
    t,k=r["terminal"],r["cleanup"]
    need(t.get("status")=="ACTUAL_PUBLIC_OLD_UI_SIGNED_UPDATE_AND_SHELL_WRAPPERS_PASS" and t.get("old")=="0.1.1"
         and t.get("next")=="0.1.2" and t.get("noSeededUpdate") is True
         and t.get("productionSignerInvoked") is False and t.get("newRelease") is False,
         "terminal evidence missing or forbidden action")
    # Windows PowerShell can serialize an empty array explicitly as [].
    need(k.get("forced")==[] and k.get("remainingLinks")==[] and k.get("remainingAppOrHelper")==0
         and k.get("cursorRestored") is True and k.get("hostedDisposable") is True,
         "owned cleanup not complete without forced termination")
    return {"oldPID":oldpid,"newPID":newpid,"freshPID":cur["pid"],"realStages":len(STAGES),
            "installedSHA256":NEW_EXE,"oldBackupSHA256":OLD_EXE,"publicFeedSHA256":FEED,
            "oldPreConsentAndNewReadyAndClosedPrefsSHA256":s["preferencesSHA256"],
            "weeklyInvokeReturned":r["weekly-menu"]["invokeReturned"],"consentInvokeReturned":r["consent"]["invokeReturned"],
            "freshAndRecoveryShell":True,"productionSignerInvoked":False,"pass":True}

def main():
    p=argparse.ArgumentParser()
    p.add_argument("evidence",type=Path);p.add_argument("expected_qa_commit");p.add_argument("output",type=Path)
    a=p.parse_args()
    rows={k:json.loads((a.evidence/(k+".json")).read_text(encoding="utf-8-sig")) for k in STAGES}
    out=reduce_receipts(rows,a.expected_qa_commit)
    with a.output.open("x",encoding="utf-8") as f:json.dump(out,f,indent=2);f.write("\n")
    print(json.dumps(out,separators=(",",":")))

if __name__=="__main__":main()
