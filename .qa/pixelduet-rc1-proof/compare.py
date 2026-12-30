"""INERT hosted QA-only verifier. Static binary evidence, no app execution."""
import hashlib, json, pathlib, re, struct, subprocess, sys, zipfile, io, os
SOURCE='09f3a1718101869be042feee76583b16e842b733'
TREE='e9d96329f027423097f9ded52701fc63a56c1ada'
BRANCH='refs/heads/qa/pixelduet-go-rc1-build-proof-1229'
OLD_EXE='39d9df2a6ecd0ce7294e901e0d86764721acfc87a9b6e92b387ae4dffbbc6c5a'
ZIPHASH={'stable':'d32fac0b088b92c35df5c230fd5e8a71f3b68c5196c5c53dd349cbcb989e1847','preview':'61a1e4799954a7cebdfb27f688eff6b9aca04c166e2918ccfb07376ecd30f8e0'}
OLD_GO='cd2b16395b939317e74e2237612ebd7a95cca6d423427f71905fb26341cdb109'
VERSIONS={'stable':'go1.27.5','preview':'go1.28rc1'}
PATHS={'.github/workflows/pixelduet-go-rc1-build-proof.yml','.qa/pixelduet-rc1-proof/expected-product-tree.txt','.qa/pixelduet-rc1-proof/run-build-proof.ps1','.qa/pixelduet-rc1-proof/compare.py'}
ASSETS={'atlas.bin':(176726,'8e49dbf60b09a9c7bffb70da7ca86c411a5c06ecd971f492efa958ba954e025d',b'\x78\xda'),'catalog.json':(22279,'ee19bc16374f8c3875aa40e2f8abc1fbbbd385f8e1712370453f0de70874a37f',b'{"poses":')}
TESTS={'TestCompleteCatalog','TestAllMovementsReachable','TestLongRunBoundedInteractive','TestReducedMotionAndQuiet','TestVitalHysteresis','TestUpdatePinAndTamper','TestPowerSaverSuppressesOnlyAutoplay','TestWindowsStructureLayout','TestNativeReadings','TestAtomicUpgradeAndRollback','TestRealChildFailureRestoresOriginalBytes','TestInterruptedRecoveryNeverClobbersUnknownImage','TestNextUpgradeReplacesExistingBackup','TestAllOwnedCyclePixels','TestOwnedCycleMalformedAndRecovery','TestOwnedCyclesIndependentConcurrentOwners'}
SUB=['TestRealChildFailureRestoresOriginalBytes/exit','TestRealChildFailureRestoresOriginalBytes/hang']
def need(v,w):
 if not v: raise ValueError(w)
def sha(b):return hashlib.sha256(b).hexdigest()
def data(p,cap=32*2**20):
 need(p.is_file() and not p.is_symlink() and 0<p.stat().st_size<=cap, f'invalid bounded file: {p.name}')
 return p.read_bytes()
def obj(p):return json.loads(data(p).decode('utf-8-sig'))
def git(root,*args):
 return subprocess.check_output(['git','-C',str(root),*args],timeout=15).decode('utf-8').strip()
def rows(s):
 d={}
 for line in s.splitlines():
  left,p=line.split('\t');mode,kind,h,size=left.split()
  need(p not in d and kind=='blob' and mode in ('100644','100755') and bool(re.fullmatch('[0-9a-f]{40}',h)), 'wrong/duplicate leaf')
  need(p and not p.startswith('/') and '\\' not in p and all(x not in ('','.','..') for x in p.split('/')),'invalid path')
  d[p]=(mode,h,int(size))
 return d
def tree_hash(leaves):
 def build(items):
  direct=[];sub={}
  for p,(mode,h,_) in items.items():
   first,sep,rest=p.partition('/')
   if sep:sub.setdefault(first,{})[rest]=(mode,h,_)
   else:direct.append((first.encode(),first.encode(),mode.encode(),h))
  for name,kids in sub.items():n=name.encode();direct.append((n+b'/',n,b'40000',build(kids)))
  b=b''.join(m+b' '+n+b'\0'+bytes.fromhex(h) for _,n,m,h in sorted(direct))
  return hashlib.sha1(b'tree '+str(len(b)).encode()+b'\0'+b).hexdigest()
 return build(leaves)
def exact_expected(path):
 x=rows(data(path).decode('utf-8-sig'));need(len(x)==89 and tree_hash(x)==TREE,'exact parent leaf roster mismatch');return x
def validate_event(env,event,head,parents,actual,expected):
 need(env.get('GITHUB_ACTIONS')=='true' and env.get('GITHUB_REPOSITORY')=='sundaysebasidian-byte/PixelDuet' and env.get('GITHUB_EVENT_NAME')=='push' and env.get('GITHUB_REF')==BRANCH and env.get('GITHUB_RUN_ATTEMPT')=='1' and env.get('RUNNER_OS')=='Windows' and env.get('RUNNER_ARCH')=='X64','wrong official hosted event')
 need(bool(re.fullmatch('[1-9][0-9]+',env.get('GITHUB_RUN_ID',''))) and env.get('GITHUB_JOB')=='windows-build-proof','wrong run/job')
 need(event.get('ref')==BRANCH and event.get('before')=='0'*40 and event.get('created') is True and event.get('forced') is False and event.get('deleted') is False and event.get('after')==head==env.get('GITHUB_SHA'),'not exact new nonforce branch creation')
 need(parents==[SOURCE],'wrong sole parent')
 need(set(actual)-set(expected)==PATHS and set(expected)<=set(actual) and all(actual[p]==v for p,v in expected.items()),'wrong exact QA scope')
 return tree_hash(actual)
def scope(qa,expected_path):
 want=exact_expected(expected_path)
 head=git(qa,'rev-parse','HEAD');parents=git(qa,'show','-s','--format=%P','HEAD').split()
 actual=rows(git(qa,'ls-tree','-r','-l','HEAD'))
 e=obj(pathlib.Path(os.environ['GITHUB_EVENT_PATH']))
 actualtree=validate_event(os.environ,e,head,parents,actual,want)
 need(actualtree==git(qa,'rev-parse','HEAD^{tree}') and git(qa,'rev-parse',SOURCE+'^{tree}')==TREE,'real Git tree mismatch')
 return {'source':SOURCE,'tree':TREE,'productLeaves':len(want),'qaHead':head,'qaTree':actualtree,'qaLeaves':len(actual),'run':int(os.environ['GITHUB_RUN_ID']),'attempt':1,'job':'windows-build-proof','event':'new branch creation','scope':'build-only; no app launch, no release'}
def worktree(root,expected):
 need(git(root,'rev-parse','HEAD')==SOURCE and git(root,'rev-parse','HEAD^{tree}')==TREE and rows(git(root,'ls-tree','-r','-l','HEAD'))==expected,'isolated exact source checkout mismatch')
 hashes={}
 for p in expected:
  f=root/p; b=data(f,64*2**20)
  hashes[p]={'bytes':len(b),'sha256':sha(b)}
 return hashes
def tests(raw):
 s=raw.decode('utf-8-sig');top=re.findall(r'^--- PASS: (Test[A-Za-z0-9_]+) \(',s,re.M);sub=re.findall(r'^\s+--- PASS: (TestRealChildFailureRestoresOriginalBytes/(?:exit|hang)) \(',s,re.M)
 need(len(top)==len(set(top))==16 and set(top)==TESTS and sub==SUB and not re.search(r'^\s*--- (?:FAIL|SKIP):',s,re.M),'exact existing test and subtest roster mismatch')
 return top,sub
def take(b,o,n):
 need(0<=o<=len(b) and 0<=n<=len(b)-o,'invalid PE offset')
 return b[o:o+n]
def varint(b,i):
 v=0;shift=0
 while shift<=63:
  a=take(b,i,1)[0];i+=1;v|=(a&127)<<shift
  if a<128:return v,i
  shift+=7
 raise ValueError('oversized varint')
def inspect(b,version):
 need(b[:2]==b'MZ' and len(b)>=64,'not PE')
 off=struct.unpack('<I',take(b,0x3c,4))[0];need(take(b,off,4)==b'PE\0\0','not PE')
 machine,n,_,_,_,opt,_=struct.unpack('<HHIIIHH',take(b,off+4,20));need(machine==0x8664 and 1<=n<=32 and opt>=112,'not x64 PE')
 o=off+24;need(struct.unpack('<H',take(b,o,2))[0]==0x20b,'not PE32+')
 image=struct.unpack('<I',take(b,o+56,4))[0];need(image>0,'bad image size')
 sections=[];names=set()
 for i in range(n):
  x=take(b,o+opt+40*i,40);name=x[:8].split(b'\0')[0].decode('ascii')
  vsize,vaddr,rsize,rptr=struct.unpack_from('<IIII',x,8);chars=struct.unpack_from('<I',x,36)[0]
  need(name and name not in names and vaddr<image and vsize<=image-vaddr,'invalid section')
  if rsize:take(b,rptr,rsize)
  sections.append(dict(name=name,virtualBytes=vsize,rawBytes=rsize,virtualAddress=vaddr,rawOffset=rptr,characteristics=chars));names.add(name)
 need('.data' in names,'missing data section')
 marker=b'\xff Go buildinf:';found=[];at=0
 while True:
  at=b.find(marker,at)
  if at<0:break
  if at%16==0:
   h=take(b,at,32);need(h[14]==8 and h[15]&2,'unexpected Go build-info encoding')
   size,start=varint(b,at+32);v=take(b,start,size).decode('ascii');found.append((at,v))
  at+=len(marker)
 need(len(found)==1 and found[0][1]==version,'wrong/ambiguous Go executable version')
 embedded={}
 for label,(size,digest,prefix) in ASSETS.items():
  at=b.find(prefix);hits=[]
  while at>=0 and at+size<=len(b):
   if sha(b[at:at+size])==digest:hits.append(at)
   at=b.find(prefix,at+1)
  need(len(hits)==1,'wrong exact embedded asset: '+label)
  embedded[label]={'bytes':size,'sha256':digest,'offset':hits[0]}
 extra=sum(max(0,x['virtualBytes']-x['rawBytes']) for x in sections)
 d=next(x for x in sections if x['name']=='.data')
 return {'sha256':sha(b),'bytes':len(b),'imageBytes':image,'dataZeroFillBytes':max(0,d['virtualBytes']-d['rawBytes']),'totalSectionZeroFillBytes':extra,'goBuildInfo':found[0][1],'sections':sections,'embedded':embedded}
def compare_static(a,b):
 need(a['sha256']==OLD_EXE and a['goBuildInfo']==VERSIONS['stable'] and b['goBuildInfo']==VERSIONS['preview'] and a['sha256']!=b['sha256'],'wrong stable/preview exact identity')
 need(a['dataZeroFillBytes']==33921848,'stable historical data zero-fill drift')
 delta=a['totalSectionZeroFillBytes']-b['totalSectionZeroFillBytes']
 # Predeclared static material threshold only; NOT an RSS or CPU gate.
 return {'sectionZeroFillReductionBytes':delta,'requiredReductionBytes':24*2**20,'maximumPreviewSectionZeroFillBytes':8*2**20,'previewSectionZeroFillBytes':b['totalSectionZeroFillBytes'],'staticMaterial':delta>=24*2**20 and b['totalSectionZeroFillBytes']<=8*2**20}
def check_one(root,ev,label):
 version=VERSIONS[label];td=ev/label;tool=obj(td/'toolchain.json')
 need(tool['Label']==label and tool['Version']=='go version '+version+' windows/amd64' and tool['OfficialZipSHA256']==ZIPHASH[label] and bool(re.fullmatch('[0-9a-f]{64}',tool['GoExeSHA256'])),'wrong official tool identity')
 if label=='stable':need(tool['GoExeSHA256']==OLD_GO,'stable compiler identity mismatch')
 need(tool['GoEnv']['GOTOOLCHAIN']=='local' and tool['GoEnv']['CGO_ENABLED']=='0' and tool['GoEnv']['GOOS']=='windows' and tool['GoEnv']['GOARCH']=='amd64' and tool['GoEnv']['GOWORK']=='off' and tool['GoEnv']['GOPROXY']=='off' and tool['GoEnv']['GOSUMDB']=='off' and tool['GoEnv']['GOAMD64']=='v1' and tool['GoEnv']['GOFIPS140']=='off' and tool['GoEnv']['GOEXPERIMENT']=='','unexpected Go environment')
 download=obj(td/'official-download.json');need(download['SHA256']==ZIPHASH[label] and download['URL']=='https://go.dev/dl/'+version+'.windows-amd64.zip' and download['Bytes']>0,'wrong official download identity')
 need(tool['GoEnv']['GOVERSION']==version and tool['GoEnv']['GOENV']=='off' and tool['GoEnv']['GOFLAGS']=='-v','unexpected selected build flags')
 for key,expected in [('GOROOT',td/'toolchain/go'),('GOCACHE',td/'gocache'),('GOMODCACHE',td/'gomodcache'),('GOPATH',td/'gopath')]:
  need(pathlib.PureWindowsPath(tool['GoEnv'][key])==pathlib.PureWindowsPath(str(expected)),'wrong isolated toolchain cache: '+key)
 raw=data(td/'build-console.log');top,sub=tests(raw)
 exe=data(td/'dist/PixelDuet.exe');pkg=data(td/'dist/Pixel-Duet-Windows-x64.zip')
 with zipfile.ZipFile(io.BytesIO(pkg)) as z:
  need(z.testzip() is None and set(z.namelist())=={'PixelDuet.exe','install.cmd','recover.cmd','README.md','LICENSE'} and len(z.namelist())==5 and z.read('PixelDuet.exe')==exe,'old package contract mismatch')
 for k,(n,h,_) in ASSETS.items():
  b=data(root/'Windows/art'/k);need(len(b)==n and sha(b)==h,'generated asset changed')
 pe=inspect(exe,version)
 return {'toolchain':tool,'officialDownload':download,'testLogSHA256':sha(raw),'methods':top,'subtests':sub,'packageSHA256':sha(pkg),'pe':pe}
def write(p,x):
 need(not p.exists(),'output already exists')
 p.write_text(json.dumps(x,indent=2)+'\n',encoding='utf-8')
def main(argv):
 mode=argv[1];qa=pathlib.Path(argv[2]);ev=pathlib.Path(argv[3]);expect=qa/'.qa/pixelduet-rc1-proof/expected-product-tree.txt'
 s=scope(qa,expect);w=exact_expected(expect)
 if mode=='preflight':
  write(ev/'scope.json',s)
 elif mode=='worktrees':
  a=worktree(ev/'stable-source',w);b=worktree(ev/'preview-source',w);need(a==b,'raw checked-out source bytes differ')
  write(ev/'raw-source-pins.json',a)
 elif mode in VERSIONS:
  root=ev/(mode+'-source');pins=worktree(root,w);need(pins==obj(ev/'raw-source-pins.json'),'tracked source bytes changed during build')
  row=check_one(root,ev,mode);write(ev/mode/'verified-build.json',row)
 elif mode=='compare':
  need(s==obj(ev/'scope.json'),'same run scope changed')
  a=obj(ev/'stable/verified-build.json');b=obj(ev/'preview/verified-build.json')
  need(worktree(ev/'stable-source',w)==worktree(ev/'preview-source',w)==obj(ev/'raw-source-pins.json'),'source bytes changed at final join')
  need(a==check_one(ev/'stable-source',ev,'stable') and b==check_one(ev/'preview-source',ev,'preview'),'raw outputs changed at final join')
  need(a['toolchain']['Python']==b['toolchain']['Python'],'Python toolchain differs')
  out=compare_static(a['pe'],b['pe'])
  write(ev/'static-comparison.json',{'scope':s,'staticOnly':True,'performanceApproval':False,'productionApproval':False,'stable':a,'preview':b,'comparison':out})
  need(out['staticMaterial'],'static material threshold missed; retain raw')
 else:raise ValueError('unknown exact proof operation')
if __name__=='__main__':main(sys.argv)
