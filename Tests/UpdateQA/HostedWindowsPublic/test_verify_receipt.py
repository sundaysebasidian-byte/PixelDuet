"""Synthetic receipt-reducer tests only: no native proof or user action."""
import copy
import unittest
from verify_receipt import OLD_EXE, NEW_EXE, OLD_ZIP, NEW_ZIP, FEED, reduce_receipts
COMMIT="a"*40
PREF="b"*64
def synthetic_image(pid,digest,size):
    return {"Passed":True,"Stage":"complete","PID":pid,"ExpectedSHA256":digest,"ObservedSHA256":digest,
            "ExpectedBytes":size,"ObservedBytes":size,"ExpectedFileID":"fileid","ObservedFileID":"fileid",
            "ExpectedFinalPath":"owned.exe","ObservedFinalPath":"owned.exe"}
def synthetic_shell(pid,digest,version):
    path="C:\\isolated-"+version+"\\PixelDuet\\PixelDuet.exe"
    return {"wrapperExit":0,"wrapperPID":pid+100,"pid":pid,"exeSHA256":digest,"oldOrNewVersion":version,
            "profileWasAbsent":True,"actualReady":True,"shortcuts":[{"Name":n,"SHA256":"a"*64,"Target":path,
              "WorkingDirectory":path.rsplit("\\",1)[0]} for n in ("Desktop","Programs")]}
def synthetic():
    oldpid,newpid,freshpid=11,21,31
    r={"inputs":{"checkout":COMMIT,"hostedOnly":True,"actualRunner":"Windows","oldZIP":OLD_ZIP,"newZIP":NEW_ZIP,"oldEXE":OLD_EXE,"newEXE":NEW_EXE},
       "old-shell":synthetic_shell(oldpid,OLD_EXE,"0.1.1"),"old-shell-image":synthetic_image(oldpid,OLD_EXE,7402496),
       "preupdate-absence":{"pid":oldpid,"pendingAbsent":True,"feedAbsent":True,"helperAbsent":True,"lastCheckAbsent":True},
       "menu-owned":{"pid":oldpid,"popupOwner":oldpid,"class":"#32768","hwnd":101},
       "public-staged-before-consent":{"pid":oldpid,"dialogOwner":oldpid,"dialogHWND":102,"dialogScreenshot":True,"message":"Version 0.1.2 is ready. Install and restart?","pendingSHA256":NEW_EXE,
          "pendingBytes":7408128,"feedSHA256":FEED,"actualLastCheck":True,"helperAbsent":True,"automatic":True,"preferencesSHA256":PREF,"preConsentOldStillRunning":True,"noSeededUpdateFiles":True},
       "upgraded-image":synthetic_image(newpid,NEW_EXE,7408128),
       "upgrade":{"oldPID":oldpid,"newPID":newpid,"oldExit":0,"newExit":0,"installedSHA256":NEW_EXE,"previousSHA256":OLD_EXE,
          "oldPreConsentPrefsSHA256":PREF,"newReadyPrefsSHA256":PREF,"newPrefsSHA256":PREF,"automatic":True,"helperRetired":True,"pendingRetired":True,"journalRetired":True},
       "recovery-shell":{"wrapperExit":0,"wrapperPID":51,"restoredSHA256":OLD_EXE,"preferencesSHA256":PREF,"simulatedInterruptedJournal":True,"journalRetired":True},
       "current-shell":synthetic_shell(freshpid,NEW_EXE,"0.1.2"),"current-shell-image":synthetic_image(freshpid,NEW_EXE,7408128),
       "fresh-defaults":{"pid":freshpid,"automatic":False,"reduce":False,"position":True,"behavior":0,"outfits":[0,0],"preferencesSHA256":PREF},
       "terminal":{"status":"ACTUAL_PUBLIC_OLD_UI_SIGNED_UPDATE_AND_SHELL_WRAPPERS_PASS","old":"0.1.1","next":"0.1.2","noSeededUpdate":True,"productionSignerInvoked":False,"newRelease":False},
       "cleanup":{"forced":[],"remainingLinks":[],"remainingAppOrHelper":0,"cursorRestored":True,"hostedDisposable":True}}
    for stage,purpose,label,aid in [("weekly-menu","actual opt-in weekly check","Check weekly",""),("consent","actual owned install and restart confirmation","Yes","6")]:
       a={"pid":oldpid,"attempts":1,"purpose":purpose,"label":label,"automationID":aid}
       r[stage+"-attempt"]=a.copy();r[stage]={**a,"invokeReturned":True}
    return r
class TestSyntheticOnly(unittest.TestCase):
    def test_complete_synthetic_shape(self): self.assertTrue(reduce_receipts(synthetic(),COMMIT)["pass"])
    def test_provider_exception_is_not_retry_or_pass_without_actual_stage(self):
        d=synthetic();d["consent"]["invokeReturned"]=False
        self.assertFalse(reduce_receipts(d,COMMIT)["consentInvokeReturned"])
        del d["upgraded-image"]
        with self.assertRaises(ValueError):reduce_receipts(d,COMMIT)
    def test_prior_false_positive_late_baseline_is_rejected(self):
        d=synthetic();d["public-staged-before-consent"]["preferencesSHA256"]="c"*64
        # New-ready and new-close agree, but do not match the actual old baseline.
        with self.assertRaises(ValueError): reduce_receipts(d,COMMIT)
        d=synthetic();d["upgrade"]["newReadyPrefsSHA256"]="c"*64
        with self.assertRaises(ValueError): reduce_receipts(d,COMMIT)
        d=synthetic();d["public-staged-before-consent"]["preConsentOldStillRunning"]=False
        with self.assertRaises(ValueError): reduce_receipts(d,COMMIT)
    def test_adverse(self):
        cases=[("inputs","checkout","b"*40),("preupdate-absence","feedAbsent",False),
               ("menu-owned","popupOwner",999),("weekly-menu","attempts",2),("public-staged-before-consent","dialogOwner",999),("public-staged-before-consent","feedSHA256","c"*64),
               ("consent","automationID","7"),("upgraded-image","ObservedSHA256",OLD_EXE),
               ("upgrade","newPID",11),("upgrade","newPrefsSHA256","c"*64),
               ("recovery-shell","simulatedInterruptedJournal",False),("fresh-defaults","automatic",True),
               ("terminal","productionSignerInvoked",True),("cleanup","remainingAppOrHelper",1),
               ("cleanup","forced",[{"ID":11}]),("current-shell","shortcuts",[])]
        for stage,field,value in cases:
            d=synthetic();d[stage][field]=value
            with self.subTest(stage=stage,field=field),self.assertRaises(ValueError):
                reduce_receipts(d,COMMIT)
if __name__=="__main__":unittest.main()
