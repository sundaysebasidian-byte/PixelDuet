"""Strict prospective native A/B reducer. Never creates launch evidence."""
from pathlib import Path
import argparse,hashlib,json,math,statistics,sys,re
from oracle import Oracle
CANDIDATE='3cc4fa6414100b6313da8edf0164ffd3fc3d575fe726598277dc5bb509cf149a'
BASELINE='54598eb44f510fbbf5fa9a76b21d968020a7aac3d32c8a79d19b20b5ff45a0d8'
BASECOMMIT='7dd710b6a9f49dc1c242ba08450a4ef81103c83d'
BASETREE='6509074c5ce1e14910d4100dbf73adbb8a0f080f'
CONTRACT='e0f4987062c2c38ff00138aaf79f62edbbc995017a538c8f5e8baad6d261ca40'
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
 r=obj(directory/'phase.json');duration=80000;active=name=='active';slots=32
 need(not diagnostic or active,'diagnostic must be active only')
 need(r['Name']==name and r['PID']==pid and r['DurationExpectedMS']==duration and r['Started'] is True and r['Completed'] is True and r['Failure'] is None and r['CancelledCapture'] is None,'phase failure or wrong identity')
 s=r['Samples']
 expected=list(range(0,duration+1,1000))
 if expected[-1]!=duration:expected.append(duration)
 need(type(s) is list and [x['SlotMS'] for x in s]==expected,'actual sample slots incomplete/reordered')
 owner=None;previous=None;overhead=[]
 for x in s:
  need(x['PID']==pid and x['CreatedFileTime']==created and all(positive(x[k]) for k in ('Controller','Orange','Cat')),'sample owner mismatch')
  exact_geometry(x['VisualGeometry'])
  identity=tuple(x[k] for k in ('Controller','Orange','Cat'))
  need(len(set(identity))==3 and (owner is None or owner==identity),'owned HWND drift')
  owner=identity
  need(all(num(x[k]) for k in ('SampleStartMS','AtMS','SampleEndMS')) and x['SlotMS']<=x['SampleStartMS']<=x['AtMS']<=x['SampleEndMS']<=x['SlotMS']+250,'sample timing invalid')
  need(type(x['CPUTicks']) is int and x['CPUTicks']>=0 and positive(x['ProcessCycles']) and positive(x['WorkingSet']) and positive(x['PrivateBytes']) and type(x['Children']) is int and x['Children']==0,'counter invalid or sampled child process')
  if previous:
   need(0<x['AtMS']-previous['AtMS']<=1500 and x['CPUTicks']>=previous['CPUTicks'] and x['ProcessCycles']>=previous['ProcessCycles'],'sample gap/CPU discontinuity')
  overhead.append(x['SampleEndMS']-x['SampleStartMS']);previous=x
 elapsed=s[-1]['AtMS']-s[0]['AtMS'];need(abs(elapsed-duration)<=250,'phase length differs')
 clicks=[]
 if active:
  need(not r['IdleStart'] and not r['IdleEnd'],'unexpected idle frames in active')
  actions=r['Actions'];expect=[(i,i%2,kind,500+i*2500+((i*37)%157)-78+off) for i in range(slots) for kind,off in [('down',0),('up',90),('frame0',350),('frame1',570)]]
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
 inc=[b['CPUTicks']-a['CPUTicks'] for a,b in zip(s,s[1:]) if b['CPUTicks']>a['CPUTicks']]
 quantum=math.gcd(*inc) if inc else None
 def subblock(a,b):
  dt=(b['AtMS']-a['AtMS'])/1000
  return {'startSlotMS':a['SlotMS'],'endSlotMS':b['SlotMS'],'elapsedSeconds':dt,'CPUcoreMSPerSecond':(b['CPUTicks']-a['CPUTicks'])/10000/dt,'cyclesPerSecond':(b['ProcessCycles']-a['ProcessCycles'])/dt}
 by_slot={x['SlotMS']:x for x in s};blocks=[subblock(by_slot[i],by_slot[i+20000]) for i in range(0,duration-19999,20000)]
 return {'cyclesStart':s[0]['ProcessCycles'],'cyclesEnd':s[-1]['ProcessCycles'],'CyclesPerSecond':(s[-1]['ProcessCycles']-s[0]['ProcessCycles'])/(elapsed/1000),'observedCPUIncrementGCD100ns':quantum,'observedCPUQuantumCoreMSPerSecond':(quantum/10000/(elapsed/1000) if quantum is not None else None),'descriptive20sBlocks':blocks,'phase':name,'elapsedMS':elapsed,'sampleCount':len(s),'CPUcoreMSPerSecond':(s[-1]['CPUTicks']-s[0]['CPUTicks'])/10000/(elapsed/1000),'CPUStartTicks':s[0]['CPUTicks'],'CPUEndTicks':s[-1]['CPUTicks'],'WorkingSetMedian':statistics.median(x['WorkingSet'] for x in s),'WorkingSetPeak':max(x['WorkingSet'] for x in s),'PrivateMedian':statistics.median(x['PrivateBytes'] for x in s),'PrivatePeak':max(x['PrivateBytes'] for x in s),'SamplingOverheadMedianMS':statistics.median(overhead),'SamplingOverheadSumMS':sum(overhead),'ambient':system(r['AmbientStart'],r['AmbientEnd'],not diagnostic),'owners':owner,'clicks':clicks}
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
def verify_image(rd,pr,pid,creation,label,expected,want_bytes):
 owner_image=obj(rd/'owner-image-check.json')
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
 need(expected_dos_equal(pr['Executable'],binding['baseline' if label=='A' else 'candidate']) and positive(pr['Session']),'actual owned expected executable and session')
 verify_image(rd,pr,pid,creation,label,expected,binding['baselineBytes' if label=='A' else 'candidateBytes'])
 need(r['Completed'] is True and r['NormalClose'] is True and r['ForcedStop'] is False and r['ExitCode']==0 and r['Remaining']==0 and r['Problem'] is None,'not a clean normally stopped actual run')
 need(r['ProfilePrefs']==start['ProfilePrefs']=='{"Behavior":1,"Outfits":[0,0],"Reduce":false,"Automatic":false}' and num(r['StartupMS']) and 0<r['StartupMS']<=12000 and r['StartupMS']==owner['StartupMS'] and num(r['WarmupMS']) and 5000<=r['WarmupMS']<=5500,'preferences and original startup/warmup gate')
 need(r['PolicyStart']==r['PolicyEnd'] and len(r['PolicyStart'])==2 and all(type(x) is int and x in (0,1) for x in r['PolicyStart']),'motion policy invalid')
 need(r['PowerStart']==r['PowerEnd'] and len(r['PowerStart'])==3 and all(type(x) is int and 0<=x<256 for x in r['PowerStart']),'power policy invalid')
 exact_geometry(owner['VisualGeometry']);ids=tuple(owner[k] for k in ('Controller','Orange','Cat'));need(all(positive(x) for x in ids) and len(set(ids))==3,'exact two pets and owner controller')
 probe=brackets(rd,pid,creation)
 phases={k:verify_phase(rd/k,k,pid,oracle,diagnostic,creation) for k in ('active',)}
 need(all(q['owners']==ids for q in phases.values()),'HWND changed between phases')
 need(probe['lastCPUTicks']<=phases['active']['CPUStartTicks'],'actual owner cumulative CPU after native probes')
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
from trace_reduce import metrics
def midpoint(x):return (x['scheduledLowerCoreMSPerSecond']+x['scheduledUpperCoreMSPerSecond'])/2
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--root',type=Path,required=True);ap.add_argument('--binding',type=Path,required=True);ap.add_argument('--contract',type=Path,required=True);ap.add_argument('--read-only',action='store_true');a=ap.parse_args()
 c=obj(a.contract);b=obj(a.binding);root=a.root;h=obj(root/'hosted-start.json');phase=obj(root/'matrix.json')
 need(c['schema']=='pixelduet-etw-occupancy-calibration-v1' and b['schema']=='pixelduet-etw-reused-input-v1' and b['baselineSHA256']==BASELINE and b['candidateSHA256']==CANDIDATE and b['baselineBytes']==c['inputs']['baselineBytes'] and b['candidateBytes']==c['inputs']['candidateBytes'],'exact reused stable inputs')
 need(h['Schema']=='pixelduet-etw-hosted-start-v1' and h['SignedMicrosoft'] is True and h['NoExistingTrace'] is True and h['DefaultDesktop'] is True and h['NoInstall'] is True and h['InputBindingSHA256']==digest(a.binding) and h['ContractSHA256']==digest(a.contract) and h['Attempt']=='1' and h['Checkout']==b['checkout'] and phase['OfficialCheckout']==h['Checkout'] and phase['OfficialRun']==h['Run'] and phase['DriverComplete'] is True and phase['Sequence']==c['sequence'],'exact hosted calibration receipt')
 o=Oracle(a.binding.parent);runs=run_set(root/'matrix',c['sequence'],b,o,False);records=[]
 for row in runs:
  rd=root/'matrix'/f"run-{row['index']}-{row['label']}"
  t=obj(rd/'owned-switches.json');m=obj(rd/'scheduled-intervals.json');tr=obj(rd/'trace-receipt.json')
  need(tr['PID']==row['pid']==m['PID'] and tr['CreatedFileTime']==row['creation']==m['CreatedFileTime'] and tr['TraceStopped'] is True and tr['NoLossOverride'] is True and positive(tr['ETLBytes']) and tr['ETLBytes']<140000000,'exact owned trace receipt')
  for fn,key in [('owned-cpudisk.txt','FilteredReportSHA256'),('trace-stats.txt','TraceStatsSHA256'),('owned-cpudisk-threads.txt','ThreadReportSHA256')]:need(digest(rd/fn)==tr[key],'xperf actual output receipt')
  need(metrics(t,rd)==m,'actual independent owner interval replay differs')
  need(abs(m['cyclesPerSecond']-row['phases']['active']['CyclesPerSecond'])<1e-6 and abs(m['CPUtimeCoreMSPerSecond']-row['phases']['active']['CPUcoreMSPerSecond'])<1e-9,'same actual counter replay')
  records.append(dict(m,label=row['label'],index=row['index']))
 for i,j in [(0,1),(2,3),(5,4)]:comparable(runs[i]['phases']['active'],runs[j]['phases']['active'])
 aa=abs(midpoint(records[1])-midpoint(records[0]))/midpoint(records[0])
 pairs=[]
 for i,j,name in [(2,3,'AB'),(5,4,'BA')]:
  x,y=records[i],records[j]
  pairs.append({'pair':name,'AIndex':i,'BIndex':j,'AInterval':[x['scheduledLowerCoreMSPerSecond'],x['scheduledUpperCoreMSPerSecond']],'BInterval':[y['scheduledLowerCoreMSPerSecond'],y['scheduledUpperCoreMSPerSecond']],'midpointRatio':midpoint(y)/midpoint(x),'robustImprovement':y['scheduledUpperCoreMSPerSecond']<x['scheduledLowerCoreMSPerSecond'],'robustAdverse':y['scheduledLowerCoreMSPerSecond']>x['scheduledUpperCoreMSPerSecond']})
 status=('ACTUAL_SCHEDULED_OCCUPANCY_LOWER_BOTH_PAIRS' if aa<=.15 and all(x['robustImprovement']for x in pairs)else 'ACTUAL_SCHEDULED_OCCUPANCY_HIGHER_BOTH_PAIRS' if aa<=.15 and all(x['robustAdverse']for x in pairs)else 'ACTUAL_CALIBRATION_INCONCLUSIVE')
 result={'schema':'pixelduet-etw-calibration-actual-v1','status':status,'AArelativeDrift':aa,'pairs':pairs,'actualOwnedNativeRuns':6,'runs':records,'productionApproval':False,'originalIntegratedPerformanceHoldUnchanged':True,'scheduledOccupancyIncludesUnseparatedInterrupts':True,'officialFilteredXperfReportIndependentReviewRequired':True}
 if not a.read_only:
  with (root/'calibration-qualification.json').open('x')as f:json.dump(result,f,indent=2);f.write('\n')
 print(json.dumps(result,indent=2))
 if status=='ACTUAL_CALIBRATION_INCONCLUSIVE':raise SystemExit(3)
if __name__=='__main__':main()
