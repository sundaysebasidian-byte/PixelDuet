"""Replay actual events for scoped reduced-motion callback proof, not full-app perf."""
import argparse,hashlib,json,math,sys
from pathlib import Path
TIMER=0x113; PAINT=0x0f; DOWN=0x201; UP=0x202; MOVE=0x200; LEAVE=0x2a3; DISP=0x7e; SESSION=0x2b1
def need(x,m):
 if not x:raise ValueError(m)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def read(p):return json.loads(p.read_text(encoding='utf-8-sig'))
def eq(a,b,tol=1e-6):return math.isfinite(a) and math.isfinite(b) and abs(a-b)<=tol
def timer(r,ctl):return r['Window']==ctl and r['Message']==TIMER and r['WParam']==1
def check_mode(root,label,e):
 p=root/label;b=read(p/'build.json');r=read(p/'native.json')
 need(b['label']==label and r['mode']==label and r['schema']=='pixelduet-actual-win32-reduced-beat-proof-v1','mode identity')
 for k in ('ordinaryExit','productionBuildExit','compileNativeExit','nativeExit'):need(b[k]==0,k)
 for file,key in [('ordinary.jsonl','ordinaryLogSHA256'),('native.log','nativeLogSHA256'),('native.json','nativeRawSHA256')]:need(sha(p/file)==b[key],file)
 need(b['atlasSHA256']==e['art']['atlas.bin'] and b['catalogSHA256']==e['art']['catalog.json'] and b['iconSHA256']==e['art']['art_windows_amd64.syso'],'art pins')
 need(b['nativeSHA256']==r['executableSHA256'] and b['nativeBytes']==r['executableBytes'] and r['pid']>0 and r['complete'] is True and r['windowsRemaining']==0,'owned native evidence')
 need(r['cursorBefore']==r['cursorAfter'] and r['foregroundBefore']==r['foregroundAfter'],'cursor/focus')
 need(len(r['ownedWindows'])==4 and len(set(r['ownedWindows']))==4 and all(x>0 for x in r['ownedWindows']),'exact four HWND')
 ctl,pet0,pet1,card=r['ownedWindows'];ev=r['events']
 need(len(ev)>30 and all(x['Window'] in r['ownedWindows'] and math.isfinite(x['AtMS']) for x in ev) and all(a['AtMS']<=b['AtMS'] for a,b in zip(ev,ev[1:])),'actual monotone owned event roster')
 ordinary=[]
 for line in (p/'ordinary.jsonl').read_text(encoding='utf-8-sig').splitlines():
  if line.lstrip().startswith('{'):ordinary.append(json.loads(line))
 need(any(x.get('Action')=='pass' and x.get('Package')=='pixelduet/windows' and not x.get('Test') for x in ordinary) and not any(x.get('Action')=='fail' for x in ordinary),'ordinary actual package pass')
 tests={x['Test'] for x in ordinary if x.get('Action')=='pass' and x.get('Test')}
 need(len(tests)>=10,'ordinary actual tests')
 if label=='A':need(b['productionSHA256']==e['stableExeSHA256'],'stable actual shipping identity')
 else:need({'TestReducedBeatParkingMatchesOriginalTicks','TestReducedBeatParkingRefusesChangedOrMovingState'}<=tests,'exact new model tests')
 q=r['quietControl'];need(q['rate']>250 and q['callbacks']==0 and not any(timer(x,ctl) and x['Phase']=='quiet-control' for x in ev),'existing quiet control')
 s=r['solo'];need(s['expectedPose']==13 and 1.25<s['initialLeftSeconds']<=1.5 and s['actualPaint'] is True and s['settled'] is True,'solo fixture')
 solo=[x for x in ev if x['Phase']=='solo' and timer(x,ctl)]
 first=next((i for i,x in enumerate(solo) if not x['Running']),None);need(first is not None,'solo rest event')
 n=first+1;lat=solo[first]['AtMS']-s['startMS']
 need(n==s['callbacksUntilRest'] and eq(lat,s['firstRestMS']) and s['initialLeftSeconds']*1000-75<=lat<=s['initialLeftSeconds']*1000+300,'solo actual timing/count')
 need(any(x['Phase'] in ('solo','solo-setup') and x['Message']==PAINT and x['Window']==pet0 and x['Pose']==13 and x['Frame']==0 for x in ev),'solo painted actual frame0')
 need((label=='A' and s['initialRate']==100 and 9<=n<=19) or (label=='B' and s['initialRate']>250 and 2<=n<=6),'preregistered solo counts')
 i=r['interrupt'];need(i['settled'] and i['secondPose']==(i['firstPose']+13)%48 and i['immediateDownRate']<=100 and i['secondLeftSeconds']>1.25,'interrupt state')
 need(any(x['Phase']=='interrupt-second' and x['Window']==pet0 and x['Message']==DOWN and x['Down']==0 and not x['Running'] and x['Rate']<=100 for x in ev) and any(x['Phase']=='interrupt-second' and x['Window']==pet0 and x['Message']==UP and x['Running'] and x['Pose']==i['secondPose'] and x['Left']>1.25 for x in ev),'interrupt actual dispatch')
 d=r['duet'];want=[[22,27],[35,20],[29,13]];seconds=[.8,.72,.86]
 need(d['score']=='Quiet applause' and d['seconds']==seconds and d['settled'] and len(d['boundaries'])==4,'real source complete score')
 firstb=d['boundaries'][0];need(firstb['Beat']==0 and firstb['AtMS']==0 and firstb['Poses']==want[0] and 0<firstb['Left']<=seconds[0],'first score boundary')
 bd=[firstb];calls=0
 for x in ev:
  if x['Phase']!='duet' or not timer(x,ctl) or len(bd)==4:continue
  calls+=1;pair=[x['Pose'],x['PoseOne']]
  if not x['Running']:
   need(bd[-1]['Beat']==2,'no skipped source beats');bd.append({'Beat':3,'AtMS':x['AtMS']-d['startMS'],'Left':0,'Poses':pair})
  elif pair!=bd[-1]['Poses']:
   j=bd[-1]['Beat']+1;need(j<3 and pair==want[j],'exact next source beat');bd.append({'Beat':j,'AtMS':x['AtMS']-d['startMS'],'Left':x['Left'],'Poses':pair})
 need(len(bd)==4 and calls==d['callbacksUntilRest'],'actual duet counts')
 paints=[[False,False] for _ in want];dur=[]
 for x in ev:
  pair=[x['Pose'],x['PoseOne']]
  if x['Phase'] in ('duet','duet-setup') and x['Message']==PAINT and x['Running'] and x['Reduced'] and x['Frame']==0 and x['FrameOne']==0 and pair in want and x['Window'] in (pet0,pet1):paints[want.index(pair)][(pet0,pet1).index(x['Window'])]=True
 for j,(a,bound) in enumerate(zip(bd,d['boundaries'])):need(a['Beat']==bound['Beat'] and a['Poses']==bound['Poses'] and eq(a['Left'],bound['Left']) and eq(a['AtMS'],bound['AtMS']),'raw boundary equality')
 for j in range(3):
  delta=bd[j+1]['AtMS']-bd[j]['AtMS'];need(bd[j]['Left']*1000-75<=delta<=bd[j]['Left']*1000+300 and all(paints[j]),'actual full source beat deadline and both paints');dur.append(delta)
 need(paints==d['actualPaints'],'duet paint equality')
 h=r['hover'];need(h['actualHit'] and h['card'] and 325<=h['firstOpenMS']<=900 and any(x['Phase']=='hover' and x['Window']==pet0 and x['Message']==MOVE for x in ev) and any(x['Phase']=='hover' and x['Card'] for x in ev),'hover real dispatch/card')
 need(r['leave']['closed'] and r['leave']['settled'] and any(x['Phase']=='leave' and x['Window']==pet0 and x['Message']==LEAVE for x in ev),'leave actual close')
 disp=r['display'];a,w=disp['actual'],disp['expected'];need(disp['settled'] and a['L']==w['L'] and a['T']==w['T'] and a['R']-a['L']==w['R'] and a['B']-a['T']==w['B'] and any(x['Phase']=='display' and x['Message']==DISP and x['Window']==ctl and x['Running'] and x['Pose']==disp['pose'] for x in ev),'owned display geometry and pose')
 suspend=r['suspend'];need(suspend['resumed'] and suspend['settled'] and suspend['suspendedWakes']==0 and not any(x['Phase']=='suspended' and timer(x,ctl) for x in ev) and any(x['Message']==SESSION and x['WParam']==7 and x['Window']==ctl and x['Suspended'] for x in ev) and any(x['Phase']=='resume' and x['Message']==SESSION and x['WParam']==8 and x['Window']==ctl and not x['Suspended'] for x in ev),'owned lock/resume')
 normal=r['normal'];need(normal['actualAnimatedAndAirborne'] and normal['settled'] and normal['controlledLocalPolicy'] and any(x['Phase']=='normal' and timer(x,ctl) and not x['Reduced'] and x['Frame']>0 and x['Y']>0 and x['Rate']<=50 for x in ev),'ordinary animate and physical motion')
 return {'mode':label,'events':len(ev),'pid':r['pid'],'ownedWindows':len(r['ownedWindows']),'remaining':r['windowsRemaining'],'ordinaryTests':len(tests),'nativeSHA256':r['executableSHA256'],'productionSHA256':b['productionSHA256'],'soloCallbacks':n,'soloReturnMS':lat,'soloLeftSeconds':s['initialLeftSeconds'],'duetCallbacks':calls,'duetBeatDurationMS':dur,'duetPaints':paints,'hoverCardMS':h['firstOpenMS'],'interrupt':True,'display':True,'suspend':True,'normalPhysicalMotion':True}
def pair(a,b):
 need(a['mode']=='A' and b['mode']=='B' and a['productionSHA256']!=b['productionSHA256'],'separate products')
 need(b['soloCallbacks']<a['soloCallbacks'] and b['duetCallbacks']<a['duetCallbacks'],'actual fewer same-scope native callbacks')
 return {'soloCallbacksSaved':a['soloCallbacks']-b['soloCallbacks'],'duetCallbacksSaved':a['duetCallbacks']-b['duetCallbacks']}
def controls():
 a={'mode':'A','productionSHA256':'old','soloCallbacks':13,'duetCallbacks':24};b={'mode':'B','productionSHA256':'new','soloCallbacks':4,'duetCallbacks':13}
 need(pair(a,b)=={'soloCallbacksSaved':9,'duetCallbacksSaved':11},'positive comparison')
 rejects=[]
 for delta in ({'mode':'A'},{'productionSHA256':'old'},{'soloCallbacks':13},{'duetCallbacks':24},{'duetCallbacks':25}):
  try:pair(a,b|delta)
  except ValueError:rejects.append(delta)
 need(len(rejects)==5,'negative comparison controls')
 return {'positive':1,'rejected':len(rejects)}
def main():
 p=argparse.ArgumentParser();p.add_argument('--root',type=Path);p.add_argument('--expected',type=Path);p.add_argument('--self-test',action='store_true');args=p.parse_args()
 c=controls()
 if args.self_test:print(json.dumps(c,sort_keys=True));return
 root=args.root;e=read(args.expected);s=read(root/'source-proof.json');g=read(root/'toolchain.json')
 need(s['official'] and s['allRawGitObjectsExact'] and s['normalization'] is False and s['oldLeaves']==97 and s['candidateLeaves']==98 and s['parent']==e['baseCommit'] and s['contractSHA256']==sha(args.expected),'official exact source')
 need(g['goVersion']=='go version go1.27.5 windows/amd64' and g['archiveSHA256']==e['go']['zipSHA256'] and g['goExeSHA256']==e['go']['exeSHA256'] and g['sourceProofSHA256']==sha(root/'source-proof.json'),'actual stable toolchain')
 a=check_mode(root,'A',e);b=check_mode(root,'B',e)
 result={'schema':'pixelduet-actual-reduced-beat-replay-v1','status':'SCOPED_NATIVE_CALLBACK_PASS_NOT_RELEASE','run':s['run'],'head':s['head'],'controls':c,'A':a,'B':b,'comparison':pair(a,b),'fullAppCPUOrWorkingSetProven':False,'productionApproval':False}
 text=json.dumps(result,indent=2,sort_keys=True)+'\n';print(text,end='')
 with (root/'review.json').open('x',encoding='utf-8') as f:f.write(text)
if __name__=='__main__':main()
