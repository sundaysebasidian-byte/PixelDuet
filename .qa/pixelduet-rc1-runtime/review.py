"""Strict prospective native A/B reducer. Never creates launch evidence."""
from pathlib import Path
import argparse,hashlib,json,math,statistics,sys,re
from oracle import Oracle
CANDIDATE='238fcb042524c7f591c5e790b18f977483d0fdc1c62755c773c80a159c870a55'
BASELINE='39d9df2a6ecd0ce7294e901e0d86764721acfc87a9b6e92b387ae4dffbbc6c5a'
BASECOMMIT='09f3a1718101869be042feee76583b16e842b733'
BASETREE='e9d96329f027423097f9ded52701fc63a56c1ada'
CONTRACT='e7d9d533460d50712ee10a086f85302b0e051f692bddac00121b6661d84c1c1d'
ATLAS='8e49dbf60b09a9c7bffb70da7ca86c411a5c06ecd971f492efa958ba954e025d'
CATALOG='ee19bc16374f8c3875aa40e2f8abc1fbbbd385f8e1712370453f0de70874a37f'
MIB=2**20
class Reject(ValueError):pass
def need(v,msg):
 if not v:raise Reject(msg)
def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def decode_json(text):
 def no_dups(pairs):
  d={}
  for k,v in pairs:
   need(k not in d,'duplicate JSON key');d[k]=v
  return d
 return json.loads(text,object_pairs_hook=no_dups,parse_constant=lambda v: (_ for _ in ()).throw(Reject('nonfinite JSON')))
def obj(p):return decode_json(p.read_text(encoding='utf-8-sig'))
def num(x):return type(x) in (int,float) and math.isfinite(x)
def positive(x):return type(x) is int and x>0
def safe_image(directory,row,name):
 need(row['Name']==name and name==Path(name).name,'wrong original capture path')
 p=directory/name;need(p.is_file() and not p.is_symlink() and 0<p.stat().st_size<2**20 and digest(p)==row['SHA256'],'missing/changed original PNG')
 return p
def system(a,b,strict=True):
 need(type(a) is list and type(b) is list and len(a)==len(b)==5 and all(type(x) is int and x>=0 for x in a+b),'ambient schema')
 need(a[3]==b[3]>0 and 0<a[4]<=a[3] and 0<b[4]<=b[3],'ambient memory identity')
 diff=[b[i]-a[i] for i in range(3)];total=diff[1]+diff[2]
 need(min(diff)>=0 and total>0 and diff[0]<=total,'ambient CPU cumulative')
 pct=100*(total-diff[0])/total;need(not strict or pct<=35,'host system CPU >35%')
 return {'systemCPUPercent':pct,'hostTotal':a[3],'availableStartPercent':100*a[4]/a[3],'availableEndPercent':100*b[4]/b[3]}
def journal_check(directory,r):
 path=directory/'journal.jsonl';need(path.is_file() and 0<path.stat().st_size<2**20,'missing/bounded durable journal')
 journal=[decode_json(line) for line in path.read_text(encoding='utf-8-sig').splitlines()]
 need(journal[0]=={'Kind':'phase-start','Name':r['Name'],'PID':r['PID']} and journal[-1]=={'Kind':'phase-end','Completed':True,'Failure':None},'journal phase boundary mismatch')
 want=[]
 if r['Name']=='idle':
  for row in r['IdleStart']:want.extend([('idle-start-begin',row),('idle-start-end',row)])
 ordered=[(x['SlotMS'],0,'sample',x) for x in r['Samples']]
 orders={'down':1,'up':2,'frame0':3,'frame1':4}
 ordered += [(x['DueMS'],orders[x['Kind']],'action',x) for x in r['Actions']]
 for _,__,kind,x in sorted(ordered,key=lambda k:k[:2]):
  if kind=='sample':want.append(('sample',x))
  else:want.extend([('action-begin',x),('action-end',x)])
 if r['Name']=='idle':
  for row in r['IdleEnd']:want.extend([('idle-end-begin',row),('idle-end-end',row)])
 need(len(journal)==len(want)+2,'journal count mismatch')
 for actual,(kind,row) in zip(journal[1:-1],want):
  need(actual.get('Kind')==kind,'journal event order mismatch')
  if kind.endswith('-begin') and kind.startswith('idle'):
   need(actual.get('Pet')==row['Pet'],'idle journal pet mismatch')
  elif kind=='action-begin':
   begin=actual.get('Row');need(type(begin) is dict and begin['Accepted'] is False and all(begin.get(k)==row[k] for k in ('Slot','Pet','Kind','DueMS','AtMS','PID','HWND')),'action begin journal mismatch')
  elif kind=='sample':
   before=actual.get('Row');need(type(before) is dict and before.keys()==row.keys() and all(before[k]==v for k,v in row.items() if k!='SampleEndMS') and before['AtMS']<=before['SampleEndMS']<=row['SampleEndMS'],'sample journal mismatch')
  else:need(actual.get('Row')==row,'journal completed row mismatch')

def capture_pair_timing(f0,f1):
 # Entire physical capture intervals fit in the prior acknowledged event envelopes.
 for e in (f0,f1):
  need(all(num(e[k]) for k in ('AtMS','AfterMS','CaptureStartMS','CaptureEndMS')) and e['AtMS']<=e['CaptureStartMS']<=e['CaptureEndMS']<=e['AfterMS'],'actual capture interval invalid')
 need(f1['CaptureStartMS']-f0['CaptureEndMS']>=120 and f1['CaptureEndMS']-f0['CaptureStartMS']<=320,'capture separation outside prospective 120..320ms')

def verify_phase(directory,name,pid,oracle,diagnostic=False,created=None):
 r=obj(directory/'phase.json');duration=2500 if diagnostic else {'idle':20000,'active':40000}[name];active=name=='active';slots=1 if diagnostic else 16
 need(not diagnostic or active,'diagnostic must be active only')
 need(r['Name']==name and r['PID']==pid and r['DurationExpectedMS']==duration and r['Started'] is True and r['Completed'] is True and r['Failure'] is None and r['CancelledCapture'] is None,'phase failure or wrong identity')
 s=r['Samples']
 expected=list(range(0,duration+1,250))
 need(type(s) is list and [x['SlotMS'] for x in s]==expected,'actual sample slots incomplete/reordered')
 owner=None;previous=None;overhead=[]
 for x in s:
  need(x['PID']==pid and x['CreatedFileTime']==created and all(positive(x[k]) for k in ('Controller','Orange','Cat')),'sample owner mismatch')
  exact_geometry(x['VisualGeometry'])
  identity=tuple(x[k] for k in ('Controller','Orange','Cat'))
  need(len(set(identity))==3 and (owner is None or owner==identity),'owned HWND drift')
  owner=identity
  need(all(num(x[k]) for k in ('SampleStartMS','AtMS','SampleEndMS')) and x['SlotMS']<=x['SampleStartMS']<=x['AtMS']<=x['SampleEndMS']<=x['SlotMS']+250,'sample timing invalid')
  need(type(x['CPUTicks']) is int and x['CPUTicks']>=0 and positive(x['WorkingSet']) and positive(x['PrivateBytes']) and type(x['Children']) is int and x['Children']==0,'counter invalid or sampled child process')
  if previous:
   need(0<x['AtMS']-previous['AtMS']<=650 and x['CPUTicks']>=previous['CPUTicks'],'sample gap/CPU discontinuity')
  overhead.append(x['SampleEndMS']-x['SampleStartMS']);previous=x
 elapsed=s[-1]['AtMS']-s[0]['AtMS'];need(abs(elapsed-duration)<=250,'phase length differs')
 clicks=[]
 if active:
  need(not r['IdleStart'] and not r['IdleEnd'],'unexpected idle frames in active')
  actions=r['Actions'];expect=[(i,i%2,kind,500+i*2500+off) for i in range(slots) for kind,off in [('down',0),('up',90),('frame0',350),('frame1',570)]]
  need([(x['Slot'],x['Pet'],x['Kind'],x['DueMS']) for x in actions]==expect,'active event roster differs')
  for i in range(slots):
   down,up,f0,f1=actions[i*4:i*4+4];pet,pose=oracle.expected_step(i)
   for e in (down,up,f0,f1):
    need(e['Accepted'] is True and e['PID']==pid and e['HWND']==owner[pet+1],'action not actual same owner')
    need(num(e['AtMS']) and num(e['AfterMS']) and e['DueMS']<=e['AtMS']<=e['AfterMS']<=e['DueMS']+200,'action late or invalid timing')
   need(type(down['Foreground']) is int and up['Foreground']==down['Foreground'] and len(down['Cursor'])==2 and all(type(v) is int for v in down['Cursor']),'click foreground/cursor identity drift')
   capture_pair_timing(f0,f1)
   p0=safe_image(directory,f0,f'slot-{i:02d}-frame0.png');p1=safe_image(directory,f1,f'slot-{i:02d}-frame1.png')
   try:seen=oracle.validate([p0,p1],pet,pose)
   except ValueError as e:raise Reject(f'slot {i}: {e}') from e
   clicks.append({'slot':i,'pet':pet,'pose':pose,'observedFrames':seen})
 else:
  need(r['Actions']==[],'unexpected idle input')
  for key,tag in [('IdleStart','start'),('IdleEnd','end')]:
   rr=r[key];need([x['Pet'] for x in rr]==[0,1],'idle capture roster')
   for n in rr:
    path=safe_image(directory,n,f"idle-{tag}-{n['Pet']}.png")
    try:matches=oracle.identify(path,n['Pet'])
    except ValueError as e:raise Reject(str(e)) from e
    need(any(p==0 for p,_ in matches),'idle expected source pixels absent')
 journal_check(directory,r)
 return {'phase':name,'elapsedMS':elapsed,'sampleCount':len(s),'CPUcoreMSPerSecond':(s[-1]['CPUTicks']-s[0]['CPUTicks'])/10000/(elapsed/1000),'CPUStartTicks':s[0]['CPUTicks'],'CPUEndTicks':s[-1]['CPUTicks'],'WorkingSetMedian':statistics.median(x['WorkingSet'] for x in s),'WorkingSetPeak':max(x['WorkingSet'] for x in s),'PrivateMedian':statistics.median(x['PrivateBytes'] for x in s),'PrivatePeak':max(x['PrivateBytes'] for x in s),'SamplingOverheadMedianMS':statistics.median(overhead),'SamplingOverheadSumMS':sum(overhead),'ambient':system(r['AmbientStart'],r['AmbientEnd'],not diagnostic),'owners':owner,'clicks':clicks}
def comparable(a,b):
 A=a['ambient'];B=b['ambient']
 need(A['hostTotal']==B['hostTotal'] and abs(A['systemCPUPercent']-B['systemCPUPercent'])<=10,'host ambient CPU mismatch')
 need(all(abs(A[k]-B[k])<=5 for k in ('availableStartPercent','availableEndPercent')),'host ambient memory mismatch')
 need(abs(a['SamplingOverheadMedianMS']-b['SamplingOverheadMedianMS'])<=1 and abs(a['SamplingOverheadSumMS']-b['SamplingOverheadSumMS'])<=250,'measurement overhead mismatch')
def paired(a,b,mode):
 comparable(a,b)
 holds=[];metrics={}
 for key,absolute in [('CPUcoreMSPerSecond',.010),('WorkingSetMedian',MIB),('PrivateMedian',MIB)]:
  old=a[key];new=b[key];ratio=new/old if old>0 else None
  metrics[key]={'before':old,'after':new,'delta':new-old,'ratio':ratio}
  if mode=='AA':
   threshold=absolute if key=='CPUcoreMSPerSecond' else 2*MIB
   if abs(new-old)>threshold and (old<=0 or abs(new-old)/old>.15):holds.append(key+' AA drift')
  elif a['phase']=='active':
   if ratio is None or ratio>.80 or old-new<absolute:holds.append(key+' 20% target unmet')
  elif new-old>absolute and (old<=0 or ratio>1.15):holds.append(key+' idle control regression')
 return {'phase':a['phase'],'mode':mode,'metrics':metrics,'holds':holds,'workingSetPeaks':[a['WorkingSetPeak'],b['WorkingSetPeak']],'privatePeaks':[a['PrivatePeak'],b['PrivatePeak']]}


def exact_geometry(g):
 need(g==[{'Pet':i,'DPI':96,'WindowWidth':64,'WindowHeight':56,'ClientWidth':64,'ClientHeight':56} for i in range(2)],'actual expected 96dpi/client geometry')
def brackets(rd,pid,creation):
 v=obj(rd/'counter-brackets.json');j=[decode_json(x) for x in (rd/'counter-brackets.jsonl').read_text(encoding='utf-8-sig').splitlines()]
 need(v['Complete'] is True and v['Count']==8 and v['PID']==pid and v['CreatedFileTime']==creation and v['Rows']==j and len(j)==8,'actual counter probe roster/journal')
 previous=-1;lat=[]
 for i,x in enumerate(j):
  need(x['slot']==i and x['PID']==pid and x['CreatedFileTime']==creation and x['Passed'] is True,'counter native owner identity')
  times=[x[k] for k in ('StartMS','NativeStartMS','NativeEndMS','EndMS')]
  need(all(num(t) for t in times) and i*100<=times[0] and times==sorted(times),'counter bracket time')
  a,n,b=(x[k] for k in ('DotNetBefore','Native','DotNetAfter'))
  need(all(type(y) is list and len(y)==3 and all(type(q) is int and q>=0 for q in y) for y in (a,n,b)),'counter raw types')
  need(previous<=a[0]<=n[0]<=b[0],'native CPU outside .NET monotonic sandwich')
  need(all(n[k]>0 and n[k]%4096==0 and min(a[k],b[k])<=n[k]<=max(a[k],b[k]) for k in (1,2)),'native memory outside .NET sandwich')
  previous=b[0];lat.append(times[2]-times[1])
 return {'count':8,'firstNativeMS':lat[0],'warmNativeMedianMS':statistics.median(lat[1:]),'lastCPUTicks':previous,'actualRowsSHA256':digest(rd/'counter-brackets.jsonl')}
def verify_image(rd,pr,pid,creation,label,expected):
 owner_image=obj(rd/'owner-image-check.json');want_bytes=7397376 if label=='A' else 7509504
 need(pr['OwnerImageProofSHA256']==digest(rd/'owner-image-check.json') and owner_image['Schema']=='pixelduet-held-process-image-proof-v3' and owner_image['PID']==pid and owner_image['CreatedFileTime']==creation and owner_image['ExpectedPath']==pr['Executable'] and owner_image['ExpectedPin']==expected and owner_image['ExpectedLength']==want_bytes,'exact held process image proof binding')
 need(owner_image['Passed'] is True and owner_image['Stage']=='complete' and owner_image['Error'] is None,'actual owner image proof did not complete')
 need(type(owner_image['ObservedImagePath']) is str and 0<len(owner_image['ObservedImagePath'])<32768 and type(owner_image['ExpectedFinalPath']) is str and type(owner_image['ObservedFinalPath']) is str and owner_image['ExpectedFinalPath'].casefold()==owner_image['ObservedFinalPath'].casefold(),'actual normalized final image path differs')
 fid=owner_image['ExpectedFileID']
 need(type(fid) is str and re.fullmatch(r'[a-f0-9]{16}:[a-f0-9]{16}:[a-f0-9]{16}',fid) and int(fid.split(':')[1]+fid.split(':')[2],16)!=0 and fid==owner_image['ObservedFileID'],'actual volume/file identity differs')
 need(owner_image['ExpectedBytes']==owner_image['ObservedBytes']==want_bytes and owner_image['ExpectedSHA256']==owner_image['ObservedSHA256']==expected,'actual same-handle byte identity differs')
 return True
def expected_dos_path(value):
 # Only rooted DOS drive input paths; this is path representation, not the
 # process image proof. The actual exact typed ExpectedPath and native final
 # paths/file identity/both SHA remain mandatory below.
 need(type(value) is str and 3<=len(value)<32768 and '\x00' not in value,'bounded rooted DOS input expected')
 import ntpath
 value=value.replace('/','\\')
 drive,tail=ntpath.splitdrive(value)
 need(re.fullmatch(r'[A-Za-z]:',drive) and tail.startswith('\\') and ':' not in tail,'drive-relative/UNC/device/ADS input refused')
 need(all(x not in ('','.','..') for x in tail[1:].split('\\')),'noncanonical input path segments')
 return ntpath.normcase(ntpath.normpath(value))
def expected_dos_equal(a,b):
 return expected_dos_path(a)==expected_dos_path(b)
def verify_run(rd,index,label,binding,oracle,diagnostic):
 r=obj(rd/'run.json');start=obj(rd/'run-start.json');owner=obj(rd/'run-owner.json');pr=obj(rd/'run-process.json')
 pid=r['PID'];creation=r['CreatedFileTime'];expected=BASELINE if label=='A' else CANDIDATE
 need(positive(pid) and type(creation) is str and re.fullmatch(r'[0-9]+',creation) and int(creation)>0,'actual owned process identity')
 need(r['Index']==start['Index']==index and r['Label']==start['Label']==label and r['ExecutableSHA256']==start['ExecutableSHA256']==pr['ExecutableSHA256']==expected and r['PID']==owner['PID']==pr['PID'] and r['CreatedFileTime']==owner['CreatedFileTime']==pr['CreatedFileTime'],'exact run/owner input binding')
 need(expected_dos_equal(pr['Executable'],binding['baseline' if label=='A' else 'preview']) and positive(pr['Session']),'actual owned expected executable and session')
 verify_image(rd,pr,pid,creation,label,expected)
 need(r['Completed'] is True and r['NormalClose'] is True and r['ForcedStop'] is False and r['ExitCode']==0 and r['Remaining']==0 and r['Problem'] is None,'not a clean normally stopped actual run')
 need(r['ProfilePrefs']==start['ProfilePrefs']=='{"Behavior":1,"Outfits":[0,0],"Reduce":false,"Automatic":false}' and num(r['StartupMS']) and 0<r['StartupMS']<=12000 and r['StartupMS']==owner['StartupMS'] and num(r['WarmupMS']) and 5000<=r['WarmupMS']<=5500,'preferences and original startup/warmup gate')
 need(r['PolicyStart']==r['PolicyEnd'] and len(r['PolicyStart'])==2 and all(type(x) is int and x in (0,1) for x in r['PolicyStart']),'motion policy invalid')
 need(r['PowerStart']==r['PowerEnd'] and len(r['PowerStart'])==3 and all(type(x) is int and 0<=x<256 for x in r['PowerStart']),'power policy invalid')
 exact_geometry(owner['VisualGeometry']);ids=tuple(owner[k] for k in ('Controller','Orange','Cat'));need(all(positive(x) for x in ids) and len(set(ids))==3,'exact two pets and owner controller')
 probe=brackets(rd,pid,creation)
 phases={k:verify_phase(rd/k,k,pid,oracle,diagnostic,creation) for k in (('active',) if diagnostic else ('idle','active'))}
 need(all(q['owners']==ids for q in phases.values()),'HWND changed between phases')
 if not diagnostic:need(probe['lastCPUTicks']<=phases['idle']['CPUStartTicks']<=phases['idle']['CPUEndTicks']<=phases['active']['CPUStartTicks'],'actual owner cumulative CPU across phases')
 else:need(probe['lastCPUTicks']<=phases['active']['CPUStartTicks'],'actual owner cumulative CPU after native probes')
 return {'index':index,'label':label,'pid':pid,'creation':creation,'startupMS':r['StartupMS'],'warmupMS':r['WarmupMS'],'policy':r['PolicyStart'],'power':r['PowerStart'],'counterProbe':probe,'ownerImageProofSHA256':pr['OwnerImageProofSHA256'],'phases':phases}
def comparable_descriptive(a,b,mode):
 try:return paired(a,b,mode)
 except Reject as e:
  # Inadmissible comparisons remain descriptive, never qualified.
  metrics={}
  for k in ('CPUcoreMSPerSecond','WorkingSetMedian','PrivateMedian'):
   x,y=a[k],b[k];metrics[k]={'before':x,'after':y,'delta':y-x,'ratio':y/x if x>0 else None}
  return {'phase':a['phase'],'mode':mode,'metrics':metrics,'holds':['comparison inadmissible: '+str(e)],'workingSetPeaks':[a['WorkingSetPeak'],b['WorkingSetPeak']],'privatePeaks':[a['PrivatePeak'],b['PrivatePeak']],'descriptiveOnly':True}
def run_set(root,sequence,binding,oracle,diagnostic,prior=()):
 dirs={p.name for p in root.iterdir() if p.is_dir()}
 need(dirs=={f'run-{i}-{s}' for i,s in enumerate(sequence)},'actual run directories missing or extra')
 runs=[];pids={x['pid'] for x in prior};births={x['creation'] for x in prior}
 for i,label in enumerate(sequence):
  x=verify_run(root/f'run-{i}-{label}',i,label,binding,oracle,diagnostic)
  need(x['pid'] not in pids and x['creation'] not in births,'actual fresh PID/creation reuse not admitted')
  pids.add(x['pid']);births.add(x['creation'])
  prev=runs[0] if runs else (prior[0] if prior else None)
  if prev:need(x['policy']==prev['policy'] and x['power']==prev['power'],'motion/power policy changed between processes')
  runs.append(x)
 return runs
def validate_input(binding_path,contract_path,root):
 b=obj(binding_path);c=obj(contract_path)
 need(b['schema']=='pixelduet-rc1-actual-input-projection-v1' and b['source']==BASECOMMIT and b['tree']==BASETREE and b['productLeaves']==89 and b['allOfficialMembersExact'] is True and b['rawSourcePinsByteIdentical'] is True and b['sameNonExeMembers'] is True and b['noBuild'] is True and b['noLaunch'] is True and b['productionApproval'] is False and b['baselineSHA256']==BASELINE and b['previewSHA256']==CANDIDATE,'actual input admission')
 need(b['stableRun']==52667338706 and b['stableArtifact']==18206446490 and b['stableOriginalTerminal']=='STATIC_ONLY_HOLD' and b['previewRun']==52668702875 and b['previewArtifact']==18207120946 and b['previewOriginalTerminal']=='PREVIEW_BUILD_ONLY_COMPLETE','exact prior stable HOLD and preview build identity')
 need(digest(contract_path)==b['contractSHA256']==CONTRACT and c['schema']=='pixelduet-rc1-same-source-native-runtime-proof-v1','exact prospective contract')
 hs=obj(root/'hosted-start.json')
 need(hs['Schema']=='pixelduet-rc1-hosted-start-v1' and hs['Checkout']==b['checkout'] and hs['ContractSHA256']==CONTRACT and hs['InputBindingSHA256']==digest(binding_path) and hs['Attempt']=='1' and positive(hs['Session']) and positive(hs['LogicalCPU']) and hs['DefaultDesktop'] is True and hs['NoInstall'] is True and hs['NativeSHA256']=='dbef08b93cbc928c0e1a43117920ba8dd1ed7cce6cdc3e03a3aba10fb9a4598c' and hs['CounterSHA256']=='c26b75115ac14cf14d4496fa979c8973b047d3c1d38e12a50b994f371fb95a68','actual owned hosted source/session receipt')
 need(type(hs['Run']) is str and re.fullmatch('[0-9]+',hs['Run']) and re.fullmatch('[0-9a-f]{40}',hs['Checkout']),'official identifiers')
 material=binding_path.parent
 for name,h in (('atlas.bin',ATLAS),('catalog.json',CATALOG)):need(digest(material/name)==h==b['embedded'][name]['sha256'] and (material/name).stat().st_size==b['embedded'][name]['bytes'],'exact same-source art material')
 return b,hs,Oracle(material)
def main():
 p=argparse.ArgumentParser();p.add_argument('--root',type=Path,required=True);p.add_argument('--binding',type=Path,required=True);p.add_argument('--contract',type=Path,required=True);p.add_argument('--mode',choices=('diagnostic','matrix'),required=True);p.add_argument('--read-only',action='store_true')
 args=p.parse_args();root=args.root;report={'schema':'pixelduet-rc1-native-runtime-review-v1','mode':args.mode,'productionApproval':False,'performanceApproval':False,'diagnosticOnlyPreview':True}
 path=root/('diagnostic-review.json' if args.mode=='diagnostic' else 'qualification.json')
 try:
  binding,hs,oracle=validate_input(args.binding,args.contract,root)
  runs=run_set(root/'diagnostic',['A','B'],binding,oracle,True)
  report.update({'officialRun':hs['Run'],'officialCheckout':hs['Checkout'],'contractSHA256':CONTRACT,'inputBindingSHA256':digest(args.binding),'diagnosticRuns':runs})
  if args.mode=='diagnostic':report['status']='DIAGNOSTIC_ACTUAL_OWNED_PIXEL_COUNTER_PASS';code=0
  else:
   prior=obj(root/'diagnostic-review.json')
   need(prior['status']=='DIAGNOSTIC_ACTUAL_OWNED_PIXEL_COUNTER_PASS' and prior['inputBindingSHA256']==report['inputBindingSHA256'] and prior['contractSHA256']==CONTRACT and prior['diagnosticRuns']==json.loads(json.dumps(runs)),'actual diagnostic prior receipt differs')
   m=obj(root/'matrix.json');seq=['A','A','A','B','B','A']
   need(m['DriverComplete'] is True and m['Sequence']==seq and m['ContractSHA256']==CONTRACT and m['BaselineSHA256']==BASELINE and m['CandidateSHA256']==CANDIDATE and m['OfficialRun']==hs['Run'] and m['OfficialAttempt']==hs['Attempt'] and m['OfficialCheckout']==hs['Checkout'],'actual full matrix identity')
   matrix=run_set(root/'matrix',seq,binding,oracle,False,runs);pairs=[]
   for a,b,mode in ((0,1,'AA'),(2,3,'AB'),(5,4,'BA')):
    for ph in ('idle','active'):
     row=comparable_descriptive(matrix[a]['phases'][ph],matrix[b]['phases'][ph],mode);row['baselineIndex']=a;row['candidateIndex']=b;pairs.append(row)
   holds=[{'pair':x['mode'],'phase':x['phase'],'reason':h} for x in pairs for h in x['holds']]
   report.update({'matrixRuns':matrix,'pairs':pairs,'holds':holds,'actualNativeRuns':8,'measuredMatrixRuns':6,'actualDiagnosticRuns':2,'performanceApproval':not holds,'status':'ACTUAL_PREVIEW_PERFORMANCE_GATE_PASS_NOT_RELEASE' if not holds else 'ACTUAL_COMPLETE_PERFORMANCE_GATE_HOLD'})
   code=0 if not holds else 3
 except (Reject,ValueError,KeyError,IndexError,TypeError,OSError) as e:
  report.update({'status':'RAW_EVIDENCE_HOLD','firstReason':str(e)});code=4
 if not args.read_only:
  with path.open('x',encoding='utf-8') as f:json.dump(report,f,indent=2);f.write('\n')
 print(json.dumps({k:v for k,v in report.items() if k not in ('diagnosticRuns','matrixRuns')},indent=2))
 raise SystemExit(code)
if __name__=='__main__':main()
