"""Verify independent baseline build and exact retained prior native candidate.
This script computes a host input receipt; it does not authenticate official
CI metadata or start the benchmark. Root binds actual numeric job ID later.
"""
import argparse,hashlib,io,json,pathlib,re,struct,subprocess,zipfile,os
BASE='7dd710b6a9f49dc1c242ba08450a4ef81103c83d'
TREE='6509074c5ce1e14910d4100dbf73adbb8a0f080f'
CANDIDATE='39d9df2a6ecd0ce7294e901e0d86764721acfc87a9b6e92b387ae4dffbbc6c5a'
CANDIDATE_ZIP='6e5406237377bfaa5a8fea4c34c6d1243ca82999a0845cdb8b60a33e83a536dc'
GO='go version go1.27.5 windows/amd64'
GO_SHA='cd2b16395b939317e74e2237612ebd7a95cca6d423427f71905fb26341cdb109'
ASSETS={'atlas.bin':(176726,'8e49dbf60b09a9c7bffb70da7ca86c411a5c06ecd971f492efa958ba954e025d',b'\x78\xda'),'catalog.json':(22279,'ee19bc16374f8c3875aa40e2f8abc1fbbbd385f8e1712370453f0de70874a37f',b'{"poses":')}
TESTS=['TestCompleteCatalog','TestAllMovementsReachable','TestLongRunBoundedInteractive','TestReducedMotionAndQuiet','TestVitalHysteresis','TestUpdatePinAndTamper','TestPowerSaverSuppressesOnlyAutoplay','TestWindowsStructureLayout','TestNativeReadings','TestAtomicUpgradeAndRollback','TestRealChildFailureRestoresOriginalBytes','TestInterruptedRecoveryNeverClobbersUnknownImage','TestNextUpgradeReplacesExistingBackup']
def require(ok,reason):
 if not ok:raise ValueError(reason)
def sha(b):return hashlib.sha256(b).hexdigest()
def read(p):
 require(p.is_file() and not p.is_symlink() and 0<p.stat().st_size<=24*2**20,'bounded file absent/invalid')
 return p.read_bytes()
def obj(p):return json.loads(read(p).decode('utf-8-sig'))
def git(p,*args):return subprocess.check_output(['git','-C',str(p),*args],text=True,timeout=15).strip()
def embedded(exe):
 require(exe[:2]==b'MZ' and len(exe)>=64,'invalid PE')
 pos=struct.unpack_from('<I',exe,0x3c)[0]
 require(pos+6<=len(exe) and exe[pos:pos+4]==b'PE\0\0' and struct.unpack_from('<H',exe,pos+4)[0]==0x8664,'not actual x64 PE')
 out={}
 for name,(size,digest,prefix) in ASSETS.items():
  i=exe.find(prefix);found=[]
  while i>=0 and i+size<=len(exe):
   if sha(exe[i:i+size])==digest:found.append(i)
   i=exe.find(prefix,i+1)
  require(len(found)==1,'exact unique embedded bytes absent: '+name)
  out[name]={'bytes':size,'sha256':digest,'offset':found[0]}
 return out
def package(exe,archive):
 with zipfile.ZipFile(io.BytesIO(archive)) as z:
  require(z.testzip() is None and set(z.namelist())=={'PixelDuet.exe','install.cmd','recover.cmd','LICENSE','README.md'} and len(z.namelist())==5,'package roster/CRC mismatch')
  require(z.read('PixelDuet.exe')==exe,'packed executable bytes differ')
def baseline_tests(raw):
 s=raw.decode('utf-8-sig');tests=re.findall(r'^--- PASS: (Test[A-Za-z0-9_]+) \(',s,re.M);sub=re.findall(r'^\s+--- PASS: (TestRealChildFailureRestoresOriginalBytes/(?:exit|hang)) \(',s,re.M)
 require(len(tests)==len(set(tests))==13 and set(tests)==set(TESTS) and sub==['TestRealChildFailureRestoresOriginalBytes/exit','TestRealChildFailureRestoresOriginalBytes/hang'] and not re.search(r'^\s*--- (?:FAIL|SKIP):',s,re.M),'baseline exact native test roster mismatch')
 return tests,sub
def main():
 p=argparse.ArgumentParser();p.add_argument('--baseline-source',type=pathlib.Path,required=True);p.add_argument('--baseline-dist',type=pathlib.Path,required=True);p.add_argument('--build-evidence',type=pathlib.Path,required=True);p.add_argument('--candidate-download',type=pathlib.Path,required=True);p.add_argument('--qa-source',type=pathlib.Path,required=True);p.add_argument('--out',type=pathlib.Path,required=True);a=p.parse_args()
 require(os.environ.get('GITHUB_ACTIONS')=='true' and os.environ.get('GITHUB_EVENT_NAME')=='push' and os.environ.get('GITHUB_REF')=='refs/heads/qa/pixelduet-full-app-ab-1229' and os.environ.get('GITHUB_RUN_ATTEMPT')=='1' and os.environ.get('RUNNER_OS')=='Windows' and os.environ.get('RUNNER_ARCH')=='X64','wrong owned hosted QA event')
 require(git(a.baseline_source,'rev-parse','HEAD')==BASE and git(a.baseline_source,'rev-parse','HEAD^{tree}')==TREE,'baseline source mismatch')
 checkout=git(a.qa_source,'rev-parse','HEAD');tree=git(a.qa_source,'rev-parse','HEAD^{tree}');require(checkout==os.environ['GITHUB_SHA'],'QA checkout mismatch')
 b=read(a.baseline_dist/'PixelDuet.exe');bz=read(a.baseline_dist/'Pixel-Duet-Windows-x64.zip');build=obj(a.build_evidence/'baseline-build.json')
 require(build['Source']==BASE and build['Tree']==TREE and build['Go']==GO and build['GoSHA256']==GO_SHA and build['ExeSHA256']==sha(b) and build['ExeBytes']==len(b) and build['ZipSHA256']==sha(bz) and build['ZipBytes']==len(bz),'baseline independent build receipt mismatch')
 log=read(a.build_evidence/'baseline-build-console.log');require(build['LogSHA256']==sha(log),'baseline build log digest mismatch');tests,sub=baseline_tests(log)
 package(b,bz);bassets=embedded(b)
 for name,(size,digest,_) in ASSETS.items():
  raw=read(a.baseline_source/'Windows/art'/name);require(len(raw)==size and sha(raw)==digest,'baseline generated asset mismatch: '+name)
 croot=a.candidate_download/'pixelduet-windows-candidate';eroot=a.candidate_download/'pixelduet-windows-evidence'
 c=read(croot/'PixelDuet.exe');cz=read(croot/'Pixel-Duet-Windows-x64.zip');require(len(c)==7397376 and sha(c)==CANDIDATE and sha(cz)==CANDIDATE_ZIP and sha(b)!=sha(c),'candidate exact prior artifact bytes mismatch or same binary')
 package(c,cz);cassets=embedded(c)
 prior=obj(eroot/'checkout.json');prior_tool=obj(eroot/'toolchain.json');prior_build=obj(eroot/'build.json');prior_tests=obj(eroot/'native-tests.json')
 require(prior['Checkout']=='56295d1146ffd60a085cc9a0e2b1906d3c772d47' and prior['Tree']=='e9d96329f027423097f9ded52701fc63a56c1ada' and prior['Run']=='52453113910' and prior['Attempt']=='1' and prior['Job']=='windows-native','prior approved native identity mismatch')
 require(prior_tool['Go']==GO and prior_tool['GoSHA256']==GO_SHA and prior_tests['Pass'] is True and len(prior_tests['Actual'])==16 and len(prior_tests['Subtests'])==2 and prior_build['PackedExecutableSHA256']==CANDIDATE,'prior admission receipts mismatch')
 result={'baselineCommit':BASE,'baselineTree':TREE,'baselineSHA256':sha(b),'candidateSHA256':CANDIDATE,'candidateNativeArtifact':18116297655,'baseGo':GO,'candidateGo':GO,'baseGoSHA256':GO_SHA,'candidateGoSHA256':GO_SHA,'atlasSHA256':ASSETS['atlas.bin'][1],'catalogSHA256':ASSETS['catalog.json'][1],'baselineEmbedded':bassets,'candidateEmbedded':cassets,'baselineNativeTestMethods':tests,'baselineNativeSubtests':sub,'runID':int(os.environ['GITHUB_RUN_ID']),'attempt':1,'checkout':checkout,'qaTree':tree,'jobName':os.environ['GITHUB_JOB'],'scope':'host input receipt; root independently binds numeric official job and actual result; no measured performance yet'}
 require(result['runID']>0,'invalid run identity')
 require(not a.out.exists(),'host receipt already exists')
 a.out.write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
 print('EXACT_INPUT_BYTES_BASELINE_AND_CANDIDATE_READY_NO_PERF_CLAIM')
if __name__=='__main__':main()
