"""Owned hosted exact source projection + anonymous actual previous public binary."""
from pathlib import Path, PurePosixPath
import hashlib,json,os,subprocess,sys
def need(x,msg):
 if not x:raise ValueError(msg)
def sha(b):return hashlib.sha256(b).hexdigest()
repo=Path(os.environ['GITHUB_WORKSPACE'])
def git(*a):return subprocess.check_output(['git','-C',str(repo),*a])
def roster(rev):
 ans={}
 for row in git('ls-tree','-r','-z',rev).split(bytes([0])):
  if row:
   head,n=row.decode().split('\t');mode,t,oid=head.split();p=PurePosixPath(n)
   need(t=='blob' and mode in ('100644','100755') and n not in ans and p.as_posix()==n and not p.is_absolute() and all(v not in ('','.','..') for v in p.parts) and '\\' not in n and ':' not in n,'actual source path/type')
   ans[n]=(mode,oid)
 return ans
q=Path(sys.argv[1]);w=Path(sys.argv[2]);c=json.loads((q/'binding.json').read_bytes())
need(os.environ['GITHUB_ACTIONS']=='true' and os.environ['RUNNER_OS']=='Windows' and os.environ['RUNNER_ARCH']=='X64' and os.environ['GITHUB_REPOSITORY']=='sundaysebasidian-byte/PixelDuet' and os.environ['GITHUB_REF']=='refs/heads/'+c['branch'] and os.environ['GITHUB_RUN_ATTEMPT']=='1','host event')
head=git('rev-parse','HEAD').decode().strip();parent=git('rev-parse','HEAD^').decode().strip()
need(head==os.environ['GITHUB_SHA'] and parent==c['productCommit'] and git('rev-parse',parent+'^{tree}').decode().strip()==c['productTree'],'exact product parent')
base=roster(parent);actual=roster(head);rows=c['product'];planned={r['path']:(r['mode'],r['git']) for r in rows}
expected={'.qa/pixelduet-windows-012-ota/'+n for n in c['qaNames']}|{'.github/workflows/pixelduet-windows-012-ota.yml'}
need(len(rows)==len(planned)==len(base)==100 and base==planned and set(actual)-set(base)==expected and all(actual.get(p)==v for p,v in base.items()),'only intended QA paths; entire exact product roster')
w.mkdir(exist_ok=False);product=w/'product';product.mkdir()
for r in rows:
 b=git('cat-file','blob',r['git']);need(len(b)==r['bytes'] and sha(b)==r['sha256'] and hashlib.sha1(('blob '+str(len(b))).encode()+bytes([0])+b).hexdigest()==r['git'],'exact raw product blob')
 p=product/PurePosixPath(r['path']);p.parent.mkdir(parents=True,exist_ok=True)
 with p.open('xb') as f:f.write(b)
 need(p.read_bytes()==b,'exact source readback')
old=w/'old.exe'
subprocess.run(['curl.exe','--fail','--location','--silent','--show-error','--max-time','100','--output',str(old),c['previousPublicURL']],check=True,timeout=110)
need(old.stat().st_size==c['previousBytes'] and sha(old.read_bytes())==c['previousSHA256'],'actual anonymous old release binary')
need(sha((q/'windows-012-signed.json').read_bytes())==c['envelopeSHA256'],'actual original signed envelope')
receipt={'status':'EXACT_PREVIOUS_PUBLIC_AND_BINARY_GIT_PRODUCT_SOURCE','head':head,'parent':parent,'productTree':c['productTree'],'productLeaves':len(base),'QAPaths':sorted(expected),'priorProofRun':c['nativeProofRun'],'priorProofJob':c['nativeProofJob'],'priorProofArtifact':c['nativeProofArtifact'],'priorProofSHA256':c['priorProofSHA256'],'previousSHA256':sha(old.read_bytes()),'envelopeSHA256':c['envelopeSHA256'],'run':os.environ['GITHUB_RUN_ID'],'attempt':os.environ['GITHUB_RUN_ATTEMPT']}
(w/'input-receipt.json').write_text(json.dumps(receipt,sort_keys=True,indent=2),encoding='utf8')
print(json.dumps(receipt))
