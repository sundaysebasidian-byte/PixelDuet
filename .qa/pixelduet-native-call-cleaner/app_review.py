"""Actual fixed-count visible process repaint pressure, not general desktop averages."""
from pathlib import Path
import sys,json,hashlib,math,statistics,ntpath,re
from oracle import Oracle,rgb_png
def need(v,msg):
 if not v:raise ValueError(msg)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def obj(p):return json.loads(p.read_text(encoding='utf-8-sig'))
def num(v):return type(v) in (int,float) and math.isfinite(v)
def samepath(a,b):return ntpath.normcase(ntpath.normpath(a))==ntpath.normcase(ntpath.normpath(b))
def summary(v,quantum=0):
 aa=abs(v[1]-v[0]);floor=max(aa,quantum)
 return {'ordered':v,'AA_drift':aa,'effectFloor':floor,'AB_ratio':v[3]/v[2] if v[2] else None,'BA_ratio':v[4]/v[5] if v[5] else None,'bothLowerBeyondAAAndQuantum':min(v[2]-v[3],v[5]-v[4])>floor}
def validate_cleanup(d,end,pid,birth):
 p=d/'cleanup-trace.json';need(sha(p)==end['cleanupSHA256'],'exact cleanup trace hash')
 x=obj(p);need(x['closedPID']==pid and x['closedBirth']==birth and x['exit']==0 and x['originalOwnerHandleReleased'] is True and x['forced'] is False and x['foreign'] is False and x['remaining']==0 and x['controller']==0 and x['clean'] is True,'actual exact normal released owner')
 rows=x['trace'];need(type(rows) is list and 0<len(rows)<=100 and rows[-1]['Processes']==[] and rows[-1]['Controller']==0 and rows[-1]['ControllerPID']==0,'actual final zero windows/processes')
 last=-1
 for r in rows:
  need(num(r['AtMS']) and last<=r['AtMS']<=5500 and r['Foreign'] is False and r['ControllerPID'] in (0,pid),'actual bounded cleanup observation')
  last=r['AtMS'];need(type(r['Processes']) is list,'actual remaining process inventory')
  for q in r['Processes']:
   need(q['PID']==pid and type(q['BirthReadable'])is bool and type(q['ExitReadable'])is bool and (q['CreatedFileTime']==birth if q['BirthReadable'] else q['CreatedFileTime'] is None) and (type(q['HasExited']) is bool if q['ExitReadable'] else q['HasExited'] is None),'actual no unknown remaining identity')
 return rows
def main(root,binding,art):
 c=obj(binding);t=obj(root/'terminal.json');seq=['A','A','A','B','B','A']
 need(t['status']=='ACTUAL_FIXED_NATIVE_APP_REPAINT_COHORT_COMPLETE' and t['sequence']==seq and t['countEach']==80000 and t['bindingSHA256']==sha(binding) and t['productionApproval'] is False,'exact actual app terminal')
 o=Oracle(art);result=[];cpu_steps=[]
 for i,l in enumerate(seq):
  d=root/f'run-{i}-{l}';r=obj(d/'actual.json');end=obj(d/'terminal.json');owner=obj(d/'owner-image.json');pid=r['PID'];birth=r['birth'];h=c['baselineSHA256' if l=='A' else 'candidateSHA256'];n=c['baselineBytes' if l=='A' else 'candidateBytes']
  need(r['index']==end['index']==i and r['label']==end['label']==l and end['PID']==pid and end['exit']==0 and end['forced'] is False and end['remaining']==0 and end['problem'] is None and end['completed'] is True and end['controllerRemaining']==0 and end['foreign'] is False,'actual normal owned exit')
  cleanup_rows=validate_cleanup(d,end,pid,birth)
  need(r['ownerSHA256']==sha(d/'owner-image.json') and owner['Passed'] is True and owner['Stage']=='complete' and owner['PID']==pid and owner['CreatedFileTime']==birth and samepath(owner['ExpectedFinalPath'],owner['ObservedFinalPath']) and owner['ExpectedFileID']==owner['ObservedFileID'] and owner['ExpectedSHA256']==owner['ObservedSHA256']==h and owner['ExpectedBytes']==owner['ObservedBytes']==n,'actual exact held process')
  prefs=obj(d/'profile'/'PixelDuet'/'preferences.json');need(prefs['Behavior']==1 and prefs['Automatic'] is False and prefs['Outfits']==[0,0] and prefs['Reduce'] is False,'actual isolated default quiet')
  pixels=[[],[]]
  for group,label in ((r['idleStart'],'idle-start'),(r['idleEnd'],'idle-end'),(r['pressurePictures'],'pressure-end')):
   need(len(group)==2,'actual visible image roster')
   for pet,x in enumerate(group):
    nm=f'{label}-{pet}.png';p=d/nm;need(x['Pet']==pet and x['Name']==nm and sha(p)==x['SHA256'],'actual visible image pin')
    need(0 in {pose for pose,_ in o.identify(p,pet)},'actual quiet idle art')
    pixels[pet].append(rgb_png(p))
  need(all(len(set(x))==1 for x in pixels),'visual state unchanged during real repaint load')
  def check(s):
   need(s['PID']==pid and s['CreatedFileTime']==birth and all(type(s[k]) is int and s[k]>=0 for k in ('CPU100ns','ProcessCycles','WS','Private','GDI','UserObjects')) and s['WS']>0 and s['Private']>0 and s['WS']%4096==s['Private']%4096==0,'typed actual app counters')
   return s
  idle=r['idleSamples'];need(len(idle)==4 and [x['due'] for x in idle]==[0,5000,10000,15000] and all(num(x['at']) and x['at']>=x['due'] for x in idle),'actual idle timing')
  si=[check(x['Counters']) for x in idle]
  need(all(a['CPU100ns']<=b['CPU100ns'] and a['ProcessCycles']<=b['ProcessCycles'] for a,b in zip(si,si[1:])),'monotonic idle counters')
  before=check(r['pressureStart']);batches=r['batchRows'];need(len(batches)==40 and r['count']==80000,'actual fixed count')
  journal=d/'pressure-journal.jsonl';need(sha(journal)==r['journalSHA256'],'actual durable journal hash')
  j=[json.loads(line) for line in journal.read_text(encoding='utf-8-sig').splitlines()]
  need(len(j)==80 and all(j[2*k]=={'status':'begin','index':k,'BeginMS':b['BeginMS']} and j[2*k+1]=={'status':'end','row':b} for k,b in enumerate(batches)),'actual journal exact completed batches')
  prev=before;clock=0;allc=[before];dur=0
  for k,b in enumerate(batches):
   need(b['index']==k and b['Count']==2000 and b['Pending']==0 and num(b['ActualBatchMS']) and b['ActualBatchMS']>0 and num(b['BeginMS']) and num(b['EndMS']) and clock<=b['BeginMS']<=b['EndMS'] and b['ActualBatchMS']<=b['EndMS']-b['BeginMS']+0.001,'actual native batch timing/count')
   clock=b['EndMS'];dur+=b['ActualBatchMS'];q=check(b['Counters']);need(q['CPU100ns']>=prev['CPU100ns'] and q['ProcessCycles']>=prev['ProcessCycles'],'monotonic real process counters')
   if q['CPU100ns']>prev['CPU100ns']:cpu_steps.append(q['CPU100ns']-prev['CPU100ns'])
   prev=q;allc.append(q)
  need(r['pressureEnd']==prev and num(r['pressureMS']) and r['pressureMS']>=clock,'actual end counter')
  ambient_a,ambient_b=r['ambientStart'],r['ambientEnd'];need(len(ambient_a)==len(ambient_b)==5 and ambient_a[3]==ambient_b[3]>0,'ambient identity')
  dl=[ambient_b[k]-ambient_a[k] for k in range(3)];need(min(dl)>=0 and dl[1]+dl[2]>0 and dl[0]<=dl[1]+dl[2],'ambient CPU counter')
  result.append({'index':i,'label':l,'PID':pid,'nativePaintCount':80000,'pressureCPU100ns':prev['CPU100ns']-before['CPU100ns'],'pressureCycles':prev['ProcessCycles']-before['ProcessCycles'],'pressureWallMS':clock,'pressureNativeCallsMS':dur,'pressureWSMedian':statistics.median(x['WS'] for x in allc),'pressureWSPeak':max(x['WS'] for x in allc),'pressurePrivateMedian':statistics.median(x['Private'] for x in allc),'pressurePrivatePeak':max(x['Private'] for x in allc),'GDIDrift':prev['GDI']-before['GDI'],'UserDrift':prev['UserObjects']-before['UserObjects'],'idleCPU100ns':si[-1]['CPU100ns']-si[0]['CPU100ns'],'idleMS':idle[-1]['at']-idle[0]['at'],'idleWSMedian':statistics.median(x['WS'] for x in si),'idlePrivateMedian':statistics.median(x['Private'] for x in si),'actualMotion':r['motion'],'power':r['power'],'ambientCPUPercent':100*(1-dl[0]/(dl[1]+dl[2])),'normalExit':True,'cleanupPollRows':len(cleanup_rows),'cleanupObservedRemaining':max(len(x['Processes']) for x in cleanup_rows),'cleanupWaitMS':cleanup_rows[-1]['AtMS']})
 need(all(q['actualMotion']==result[0]['actualMotion'] and q['power']==result[0]['power'] for q in result),'actual motion/power mismatch across pairs')
 quantum=math.gcd(*cpu_steps) if cpu_steps else 0
 metrics={}
 for k in ('pressureCPU100ns','pressureCycles','pressureWallMS','pressureWSMedian','pressureWSPeak','pressurePrivateMedian','pressurePrivatePeak','idleCPU100ns','idleWSMedian','idlePrivateMedian'):
  metrics[k]=summary([q[k] for q in result],max(156250,quantum) if k.endswith('CPU100ns') else 0)
 return {'status':'ACTUAL_FIXED_NATIVE_APP_PRESSURE_COMPLETE','scope':'Whole actual owned application process under accelerated visible native WM_PAINT pressure and controlled idle. Not natural daily workload, not animation-enabled or general CPU/WS percentage; no result forces release.','rows':result,'sequence':seq,'observedCPUQuantum100ns':quantum,'metrics':metrics,'allResourceDriftNonpositive':all(x['GDIDrift']<=0 and x['UserDrift']<=0 for x in result),'wholeDesktopAverageHOLD':True,'productionApproval':False}
if __name__=='__main__':
 r=main(*map(Path,sys.argv[1:4]));out=Path(sys.argv[4]);out.write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');print(json.dumps({k:v for k,v in r.items() if k!='rows'},indent=2))
