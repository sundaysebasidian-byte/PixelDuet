"""Exact prior actual Windows product binaries; no rebuild or product changes."""
from pathlib import Path
import hashlib,json,os,subprocess,sys,zipfile
def need(x,msg):
 if not x:raise ValueError(msg)
def sha(p):
 h=hashlib.sha256()
 with p.open('rb') as f:
  for b in iter(lambda:f.read(262144),b''):h.update(b)
 return h.hexdigest()
def git(*a):return subprocess.check_output(['git','-C',os.environ['GITHUB_WORKSPACE'],*a]).decode().strip()
def roster(rev):
 ans={}
 for row in subprocess.check_output(['git','-C',os.environ['GITHUB_WORKSPACE'],'ls-tree','-r','-z',rev]).split(b'\0'):
  if row:
   h,p=row.decode().split('\t');need(p not in ans and h.split()[1]=='blob','duplicate/path/type');ans[p]=h
 return ans
q=Path(sys.argv[1]);w=Path(sys.argv[2]);branch='qa/pixelduet-windows-native-calls-cleaner-1231'
need(os.environ['GITHUB_ACTIONS']=='true' and os.environ['RUNNER_OS']=='Windows' and os.environ['RUNNER_ARCH']=='X64' and os.environ['GITHUB_REPOSITORY']=='sundaysebasidian-byte/PixelDuet' and os.environ['GITHUB_REF']=='refs/heads/'+branch and os.environ['GITHUB_RUN_ATTEMPT']=='1','exact hosted event')
head=git('rev-parse','HEAD');parent=git('rev-parse','HEAD^');base=git('rev-parse','HEAD^^')
need(head==os.environ['GITHUB_SHA'] and parent=='658e6d60a7e94fcf49dd87c125d50bca0070def0' and base=='56a00f14f3eef255ed494bf1897eaf748dac0faf' and git('rev-parse',parent+'^{tree}')=='f95379b60e44e55074122ff0fa1e182bc59a373b','same exact experimental source / released baseline')
old=roster(parent);new=roster(head);expected={'.qa/pixelduet-native-call-cleaner/'+n for n in ('application-pressure.ps1','app_review.py','intake.py','native.cs','native-redraw.cs','owned-memory-accounting.cs','oracle.py')}|{'.github/workflows/pixelduet-native-call-cleaner.yml'}
need(len(old)==97 and set(new)-set(old)==expected and all(new.get(k)==v for k,v in old.items()),'only runner QA paths; unchanged product')
w.mkdir(exist_ok=False)
archive=w/'prior-actual.zip'
with archive.open('xb') as f:subprocess.run(['gh','api','repos/sundaysebasidian-byte/PixelDuet/actions/artifacts/18278232560/zip'],stdout=f,check=True,timeout=120)
need(archive.stat().st_size==17698495 and sha(archive)=='b572727aaf81d58e4e02dcbb3ca5da9a2479081e0a553cf24b400dc570186b59','exact earlier actual artifact')
pins=[('A/PixelDuet.exe','A-product/PixelDuet.exe','d173de1fdde6a6c56e4e50e0adce43646e6fed24482ba8029c8a6edcbf23007c',7402496),
 ('B/PixelDuet.exe','B-product/PixelDuet.exe','980a0d372fac7b02a0b864dc1e9a39219365d630fc7bb03d33e7bd854f93f801',7400448),
 ('atlas.bin','atlas.bin','8e49dbf60b09a9c7bffb70da7ca86c411a5c06ecd971f492efa958ba954e025d',176726),
 ('catalog.json','catalog.json','ee19bc16374f8c3875aa40e2f8abc1fbbbd385f8e1712370453f0de70874a37f',22279)]
with zipfile.ZipFile(archive) as z:
 need(len(z.namelist())==len(set(z.namelist()))==98,'exact prior roster')
 for name,path,digest,n in pins:
  info=z.getinfo(name);need(info.file_size==n,'pinned member size');dest=w/path;dest.parent.mkdir(parents=True,exist_ok=True)
  with dest.open('xb') as f:f.write(z.read(info))
  need(sha(dest)==digest,'exact former actual product and art')
 priorA=json.loads(z.read('A/build.json').decode('utf-8-sig'));priorB=json.loads(z.read('B/build.json').decode('utf-8-sig'));render=json.loads(z.read('render/qualification.json').decode('utf-8-sig'));term=json.loads(z.read('actual-app/run-3-B/terminal.json').decode('utf-8-sig'))
 need(priorA['ordinaryExit']==priorB['ordinaryExit']==0 and priorA['productionSHA256']==pins[0][2] and priorB['productionSHA256']==pins[1][2] and render['exactPixelFramesEach']==4224 and term['exit']==0 and term['remaining']==1 and term['completed'] is False,'actual prior scoped render and cleanup HOLD')
receipt={'status':'EXACT_PRIOR_ACTUAL_BINARIES_REUSED_NO_BUILD_OR_RENDER_REPEAT','head':head,'parent':parent,'base':base,'productTree':'f95379b60e44e55074122ff0fa1e182bc59a373b','originRun':52841453509,'originJob':163575893889,'originArtifact':18278232560,'originSHA256':sha(archive),'previousStrictCleanupHOLD':term,'unchangedProductLeaves':97,'qaPaths':sorted(expected),'run':os.environ['GITHUB_RUN_ID'],'attempt':os.environ['GITHUB_RUN_ATTEMPT']}
(w/'input-receipt.json').write_text(json.dumps(receipt,indent=2,sort_keys=True),encoding='utf8')
b={'base':base,'product':parent,'productTree':receipt['productTree'],'checkout':head,'baseline':str(w/pins[0][1]),'candidate':str(w/pins[1][1]),'baselineSHA256':pins[0][2],'candidateSHA256':pins[1][2],'baselineBytes':pins[0][3],'candidateBytes':pins[1][3],'materialRoot':str(w),'productionApproval':False,'inputReceiptSHA256':sha(w/'input-receipt.json'),'scope':'Original 80k visible repaint and 15s idle per A,A,A,B,B,A. Only cleanup observation amended; no builds/render repetition or OS policy changes.'}
(w/'binding.json').write_text(json.dumps(b,indent=2,sort_keys=True),encoding='utf8');print(json.dumps(receipt))
