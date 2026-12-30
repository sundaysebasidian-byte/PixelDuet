"""Read-only replay of actual owned native timer receipts; no CPU adoption."""
import json,sys,statistics,hashlib,argparse,math
from pathlib import Path

def need(x,m):
 if not x:raise ValueError(m)
def obj(p):return json.loads(p.read_text(encoding="utf-8-sig"))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def raw_run(root,label):
 r=obj(root/label/'native.json');b=obj(root/label/'build.json')
 need(r['schema']=='pixelduet-actual-win32-quiet-proof-v1' and r['mode']==label and r['complete'] is True and r['windowsRemaining']==0 and type(r['pid']) is int and r['pid']>0,'actual native test terminal/identity')
 need(b['nativeExit']==b['ordinaryExit']==b['productionBuildExit']==b['compileNativeExit']==0 and r['executableSHA256']==b['nativeSHA256'] and r['executableBytes']==b['nativeBytes'],'actual built test executable identity')
 need(sha(root/label/'ordinary.jsonl')==b['ordinaryLogSHA256'] and sha(root/label/'native.log')==b['nativeLogSHA256'] and sha(root/label/'native.json')==b['nativeRawSHA256'],'exact logs and original evidence')
 tests=[json.loads(x) for x in (root/label/'ordinary.jsonl').read_text(encoding='utf-8-sig').splitlines() if x.startswith('{')]
 passes={x.get('Test') for x in tests if x.get('Action')=='pass' and x.get('Test')}
 required={'TestWindowsStructureLayout','TestNativeReadings','TestAtomicUpgradeAndRollback','TestRealChildFailureRestoresOriginalBytes','TestAllOwnedCyclePixels','TestOwnedCycleMalformedAndRecovery','TestOwnedCyclesIndependentConcurrentOwners'}
 if label=='B':required|={'TestQuietParkMatchesRealTickFixedPoint','TestQuietParkRetainsEveryAwakeCause','TestQuietVitalsKeepsExactlyTheExistingDeadline'}
 need(required<=passes and any(x.get('Action')=='pass' and not x.get('Test') and x.get('Package')=='pixelduet/windows' for x in tests) and not any(x.get('Action') in ('fail','skip') for x in tests),'actual ordinary and new model tests must pass')

 owned=r['ownedWindows']
 need(len(owned)==4==len(set(owned)) and all(type(x) is int and x>0 for x in owned),'owned HWND roster')
 need(r['cursorBefore']==r['cursorAfter'] and r['foregroundBefore']==r['foregroundAfter'],'global input drift')
 events=r['events']
 need(type(events) is list and 0<len(events)<1500 and all(x['Window'] in owned and type(x['AtMS']) in (int,float) and math.isfinite(x['AtMS']) for x in events) and events==sorted(events,key=lambda x:x['AtMS']),'chronological owned actual event rows')
 timer=[x for x in events if x['Message']==0x113]
 need(all(x['Window']==owned[0] and x['WParam']==1 for x in timer),'only actual app timer id1')
 quiet=[x for x in timer if x['Phase']=='quiet'];q=r['quiet']
 need(not any(x['Phase']=='quiet' and x['Message'] not in (0x113,0x000f) for x in events),'uncontrolled input/display while quiet')
 n=len(quiet)
 need(n==q['actualWakeCount'] and 15000<=q['elapsedMS']<16500 and 12000<q['lastVitalsDeltaMS']<=13000 and q['cpu']>=0,'actual quiet/vitals timing')
 need(q['lastVitalsStamp']>q['firstVitalsStamp'] and abs((q['lastVitalsStamp']-q['firstVitalsStamp'])/1e6-q['lastVitalsDeltaMS'])<100 and {x['VitalsStamp'] for x in quiet if x['VitalsStamp']!=q['firstVitalsStamp']}=={q['lastVitalsStamp']},'independent same real vitals sampling')
 if label=='A':need(q['initialRate']==250 and 45<=n<=65,'actual baseline wake count')
 else:need(q['initialRate']>250 and 1<=n<=4,'actual candidate wake count')
 hover=r['hover'];h=[x for x in events if x['Phase']=='hover' and x['Card']]
 need(hover['card'] is True and hover['actualOpaqueHit'] is True and hover['pet']==0 and h and abs(h[0]['AtMS']-hover['startMS']-hover['firstOpenMS'])<1e-6 and 325<=hover['firstOpenMS']<=900,'actual hover timeline')
 need(any(x['Phase']=='hover' and x['Message']==0x200 and x['Window']==owned[1] for x in events),'owned native mouse move')
 need(r['leave']['closed'] is True and any(x['Phase']=='leave' and x['Message']==0x2a3 for x in events) and any(x['Phase']=='leave' and not x['Card'] for x in events),'actual hover leave and closure')
 click=r['click'];cd=[x for x in events if x['Phase']=='click' and x['Message']==0x201 and x['Window']==owned[1]];cu=[x for x in events if x['Phase']=='click' and x['Message']==0x202 and x['Window']==owned[1]]
 need(len(cd)==len(cu)==1 and cd[0]['Down']==0 and cu[0]['Down']<0 and cu[0]['Running'] and cu[0]['Pose']==click['expected'] and cu[0]['SoloNext']==click['advanced']==(click['expected']+13)%48 and click['settled'] is True and 0<click['firstLeftSeconds']<=1.5,'actual direct click, new scene and clean settlement')
 display=r['display'];a,w=display['actual'],display['expectedStage']
 need(any(x['Phase']=='display' and x['Message']==0x7e and x['Window']==owned[0] for x in events) and a['L']==w['L'] and a['T']==w['T'] and a['R']-a['L']==w['R'] and a['B']-a['T']==w['B'],'actual own display handler geometry')
 need(r['suspend']['suspendedWakes']==0 and not any(x['Phase']=='suspended' for x in timer) and r['suspend']['resumed'] and r['suspend']['resumeRate']>0 and any(x['Message']==0x2b1 and x['WParam']==7 and x['Suspended'] for x in events) and any(x['Message']==0x2b1 and x['WParam']==8 and not x['Suspended'] for x in events),'owned session stop/resume')
 need(r['autoplay']['controlledLocalPolicy'] and r['autoplay']['newTick']>r['autoplay']['oldTick'] and any(x['Phase']=='autoplay' and x['Step']>r['autoplay']['oldTick'] for x in timer),'actual controlled local autoplay')
 need(r['airborne']['controlledLocalPolicy'] and r['airborne']['actualY']>0 and r['airborne']['rate']<=50 and any(x['Phase']=='airborne' and x['Y']>0 for x in timer),'actual controlled local airborne motion')
 return {'mode':label,'pid':r['pid'],'quietCount':n,'vitalsDeltaMS':q['lastVitalsDeltaMS'],'hoverOpenMS':hover['firstOpenMS'],'clickLeftSeconds':click['firstLeftSeconds'],'actualEvents':len(events),'ownedCleanup':True,'nativeRawSHA256':b['nativeRawSHA256'],'ordinaryActualExit':0,'productBuildSHA256':b['productionSHA256']}

def review(root,expected):
 e=obj(expected);src=obj(root/'source-proof.json');tool=obj(root/'toolchain.json')
 need(src['official'] is True and src['oldLeaves']==89 and src['candidateLeaves']==91 and src['allRawGitObjectsExact'] and not src['normalization'] and src['parent']==e['baseCommit'] and src['baseTree']==e['baseTree'] and src['contractSHA256']==sha(expected),'actual official exact source')
 need(tool['goVersion']=='go version go1.27.5 windows/amd64' and tool['archiveSHA256']==e['go']['zipSHA256'] and tool['goExeSHA256']==e['go']['exeSHA256'] and tool['sourceProofSHA256']==sha(root/'source-proof.json'),'same pinned stable Go toolchain')
 for label in ('A','B'):
  b=obj(root/label/'build.json')
  need(b['atlasSHA256']==e['art']['atlas.bin'] and b['catalogSHA256']==e['art']['catalog.json'],'same source art')
 a,b=raw_run(root,'A'),raw_run(root,'B')
 need(a['pid']!=b['pid'] and b['quietCount']/a['quietCount']<=.1,'prospective timer callback target/independent processes')
 return {'schema':'pixelduet-actual-quiet-timer-qualification-v1','status':'ACTUAL_SCOPED_IDLE_WAKE_PASS_NOT_RELEASE','officialRun':src['run'],'head':src['head'],'old':a,'candidate':b,'wakeReductionPercent':100*(1-b['quietCount']/a['quietCount']),'productionApproval':False,'fullAppCPUOrResidentMemoryApproval':False,'previewUsed':False}
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--root',type=Path,required=True);p.add_argument('--expected',type=Path,required=True);p.add_argument('--read-only',action='store_true');a=p.parse_args()
 try:r=review(a.root,a.expected);rc=0
 except (ValueError,KeyError,TypeError,OSError,IndexError) as e:r={'status':'HOLD','reason':str(e),'productionApproval':False};rc=3
 print(json.dumps(r,indent=2))
 if not a.read_only:
  with (a.root/'qualification.json').open('x',encoding='utf-8') as f:json.dump(r,f,indent=2)
 raise SystemExit(rc)
