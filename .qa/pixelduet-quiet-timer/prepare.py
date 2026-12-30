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
 e=json.loads(contract.read_bytes());head=git(repo,'rev-parse','HEAD').decode().strip();parent=git(repo,'rev-parse','HEAD^').decode().strip();tree=git(repo,'rev-parse','HEAD^{tree}').decode().strip()
 need(e['schema']=='pixelduet-stable-autoplay-rest-source-contract-v1' and len(e['base'])==91 and len(e['changes'])==4 and len(e['qaPaths'])==len(e['parentQA'])==6,'exact source contract')
 need(git(repo,'rev-parse','HEAD^1^{tree}').decode().strip()==e['baseTree'],'exact historical tree')
 if official:
  need(parent==e['baseCommit'] and os.environ.get('GITHUB_ACTIONS')=='true' and os.environ.get('GITHUB_REF')=='refs/heads/'+e['branch'] and os.environ.get('GITHUB_SHA')==head and os.environ.get('GITHUB_RUN_ATTEMPT')=='1','official source identity')
 old=tree_rows(e['base']);newrows={x['path']:x for x in e['base']};newrows.update({x['path']:x for x in e['changes']});new=tree_rows(newrows.values())
 need(len(old)==91 and len(new)==92 and set(old).isdisjoint(e['qaPaths']) and set(tree_rows(e['parentQA']))==set(e['qaPaths']) and roster(repo,parent)==(old|tree_rows(e['parentQA'])),'exact old full product source and prior QA');[verify_blob(repo,r) for r in e['parentQA']]
 actual=roster(repo,head)
 need(set(actual)-set(new)==set(e['qaPaths']) and set(new)<=set(actual) and all(actual[k]==v for k,v in new.items()) and len(actual)==98,'exact whole candidate product plus QA source')
 out.mkdir(exist_ok=False)
 for label,rows in [('A',e['base']),('B',list(newrows.values()))]:
  root=out/label;root.mkdir()
  for row in rows:
   p=root/PurePosixPath(row['path']);p.parent.mkdir(parents=True,exist_ok=True)
   data=verify_blob(repo,row)
   with p.open('xb') as f:f.write(data)
   need(p.read_bytes()==data,'materialized raw readback')
  actual=[p for p in root.rglob('*') if p.is_file()]
  need(len(actual)==len(rows),'materialization roster')
 receipt={'schema':'pixelduet-autoplay-rest-binary-source-proof-v1','official':official,'head':head,'parent':parent,'tree':tree,'baseTree':e['baseTree'],'contractSHA256':digest(contract.read_bytes()),'oldLeaves':91,'candidateLeaves':92,'allRawGitObjectsExact':True,'normalization':False,'run':os.environ.get('GITHUB_RUN_ID') if official else None,'sourceApproval':False}
 with (out/'source-proof.json').open('x',encoding='utf-8') as f:json.dump(receipt,f,indent=2)
 print(json.dumps(receipt))
 return receipt

if __name__=='__main__':prepare(Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[3]),official=True)
