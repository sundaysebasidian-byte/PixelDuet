"""Binary Git-object materializer; no checkout text normalization."""
from pathlib import Path,PurePosixPath
import os,sys,subprocess,json,hashlib

def need(v,m):
 if not v:raise ValueError(m)
def digest(b):return hashlib.sha256(b).hexdigest()
def git(repo,*args):return subprocess.check_output(['git','-C',str(repo),*args])
def roster(repo,rev):
 out={}
 for r in git(repo,'ls-tree','-r','-z',rev).split(bytes([0])):
  if not r:continue
  head,path=r.decode('utf-8').split('\t');mode,t,h=head.split(' ')
  pp=PurePosixPath(path)
  need(t=='blob' and mode in ('100644','100755') and path==pp.as_posix() and not pp.is_absolute() and all(x not in ('','.','..') for x in pp.parts) and '\\' not in path and ':' not in path and path not in out,'actual source path or type')
  out[path]=(mode,h)
 return out
def tree_rows(rows):
 return {x['path']:(x['mode'],x['git']) for x in rows}
def verify_blob(repo,row):
 data=git(repo,'cat-file','blob',row['git'])
 need(len(data)==row['bytes'] and digest(data)==row['sha256'] and hashlib.sha1(b'blob '+str(len(data)).encode()+bytes([0])+data).hexdigest()==row['git'],'raw Git object mismatch: '+row['path'])
 return data
def prepare(repo,out,contract,official=True):
 e=json.loads(contract.read_bytes());s=e['source'];head=git(repo,'rev-parse','HEAD').decode().strip();parent=git(repo,'rev-parse','HEAD^').decode().strip();base=git(repo,'rev-parse','HEAD^^').decode().strip();tree=git(repo,'rev-parse','HEAD^{tree}').decode().strip()
 need(e['schema']=='pixelduet-integrated-stable-full-app-proof-v1' and base==s['baseline'] and len(s['rows']['A'])==91 and len(s['rows']['B'])==97,'exact whole source contract')
 need(git(repo,'rev-parse',base+'^{tree}').decode().strip()==s['baseTree'] and git(repo,'rev-parse','HEAD^{tree}').decode().strip()==tree and git(repo,'rev-parse',parent+'^{tree}').decode().strip()==s['candidateTree'],'actual product tree chain')
 if official:
  need(os.environ.get('GITHUB_ACTIONS')=='true' and os.environ.get('GITHUB_REPOSITORY')=='sundaysebasidian-byte/PixelDuet' and os.environ.get('GITHUB_REF')=='refs/heads/'+e['branch'] and os.environ.get('GITHUB_SHA')==head and os.environ.get('GITHUB_RUN_ATTEMPT')=='1','official source identity')
 old={p:(r['mode'],r['git']) for p,r in s['rows']['A'].items()};new={p:(r['mode'],r['git']) for p,r in s['rows']['B'].items()}
 need(roster(repo,base)==old and roster(repo,parent)==new,'exact whole original and candidate')
 actual=roster(repo,head)
 need(set(actual)-set(new)==set(e['qaPaths']) and set(new)<=set(actual) and all(actual[k]==v for k,v in new.items()) and len(actual)==97+len(e['qaPaths']),'exact whole candidate plus only expected QA')
 out.mkdir(exist_ok=False)
 for label in ('A','B'):
  root=out/label;root.mkdir()
  for path,row in s['rows'][label].items():
   p=root/PurePosixPath(path);p.parent.mkdir(parents=True,exist_ok=True)
   data=verify_blob(repo,dict(row,path=path))
   with p.open('xb') as f:f.write(data)
   need(p.read_bytes()==data,'materialized raw readback')
   if os.name!='nt' and row['mode']=='100755':p.chmod(0o755)
  need(sum(p.is_file() for p in root.rglob('*'))==len(s['rows'][label]),'materialization roster')
 receipt={'schema':'pixelduet-integrated-binary-source-proof-v1','official':official,'head':head,'parent':parent,'base':base,'tree':tree,'baseTree':s['baseTree'],'productTree':s['candidateTree'],'contractSHA256':digest(contract.read_bytes()),'oldLeaves':91,'candidateLeaves':97,'allRawGitObjectsExact':True,'normalization':False,'run':os.environ.get('GITHUB_RUN_ID') if official else None,'sourceApproval':False}
 with (out/'source-proof.json').open('x',encoding='utf-8') as f:json.dump(receipt,f,indent=2)
 print(json.dumps(receipt))
 return receipt
if __name__=='__main__':prepare(Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[3]),official=True)
