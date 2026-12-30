"""Hosted-only binary artifact intake. No production ref writes, no rebuild."""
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
q=Path(sys.argv[1]);w=Path(sys.argv[2]);c=json.loads((q/'binding.json').read_bytes())
need(os.environ['GITHUB_ACTIONS']=='true' and os.environ['RUNNER_OS']=='Windows' and os.environ['RUNNER_ARCH']=='X64' and os.environ['GITHUB_REPOSITORY']=='sundaysebasidian-byte/PixelDuet' and os.environ['GITHUB_REF']=='refs/heads/'+c['branch'] and os.environ['GITHUB_RUN_ATTEMPT']=='1','host event')
head=git('rev-parse','HEAD');parent=git('rev-parse','HEAD^')
need(head==os.environ['GITHUB_SHA'] and parent==c['productCommit'] and git('rev-parse',parent+'^{tree}')==c['productTree'],'exact product parent')
base=roster(parent);actual=roster(head)
expected={'.qa/pixelduet-windows-011-ota/'+n for n in ('binding.json','intake.py','review.py','native.cs','oracle.py','ota-controller.ps1','windows-011-signed.json')}|{'.github/workflows/pixelduet-windows-011-ota.yml'}
need(len(base)==97 and set(actual)-set(base)==expected and all(actual.get(p)==v for p,v in base.items()),'only intended QA paths')
w.mkdir(exist_ok=False)
a=w/'actual-primary.zip'
with a.open('xb') as f:
 subprocess.run(['gh','api','repos/sundaysebasidian-byte/PixelDuet/actions/artifacts/18274308540/zip'],stdout=f,check=True,timeout=120)
need(a.stat().st_size==c['artifactBytes'] and sha(a)==c['artifactSHA256'],'exact earlier actual artifact')
with zipfile.ZipFile(a) as z:
 ns=z.namelist();need(len(ns)==len(set(ns))==183,'actual archive roster')
 for name,target,expected_sha,expected_bytes in [('B/PixelDuet.exe','candidate.exe',c['candidateSHA256'],c['candidateBytes']),('atlas.bin','atlas.bin','8e49dbf60b09a9c7bffb70da7ca86c411a5c06ecd971f492efa958ba954e025d',176726),('catalog.json','catalog.json','ee19bc16374f8c3875aa40e2f8abc1fbbbd385f8e1712370453f0de70874a37f',22279)]:
  info=z.getinfo(name);need(info.file_size==expected_bytes,'pinned member size')
  p=w/target
  with p.open('xb') as f:f.write(z.read(info))
  need(sha(p)==expected_sha,'pinned member hash')
old=w/'old.exe'
subprocess.run(['curl.exe','--fail','--location','--silent','--show-error','--max-time','100','--output',str(old),c['previousPublicURL']],check=True,timeout=110)
need(old.stat().st_size==c['previousBytes'] and sha(old)==c['previousSHA256'],'actual anonymous old release binary')
need(sha(q/'windows-011-signed.json')==c['envelopeSHA256'],'actual signed envelope')
receipt={'status':'EXACT_PREVIOUS_PUBLIC_AND_ACTUAL_CANDIDATE_INPUTS','head':head,'parent':parent,'productTree':c['productTree'],'productLeaves':len(base),'QAPaths':sorted(expected),'originRun':c['nativeProofRun'],'originJob':c['nativeProofJob'],'originArtifact':c['nativeProofArtifact'],'artifactSHA256':sha(a),'previousSHA256':sha(old),'candidateSHA256':sha(w/'candidate.exe'),'envelopeSHA256':sha(q/'windows-011-signed.json'),'run':os.environ['GITHUB_RUN_ID'],'attempt':os.environ['GITHUB_RUN_ATTEMPT']}
(w/'input-receipt.json').write_text(json.dumps(receipt,sort_keys=True,indent=2),encoding='utf8')
print(json.dumps(receipt))
