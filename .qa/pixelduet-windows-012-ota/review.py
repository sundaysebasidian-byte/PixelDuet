"""Independent raw reducer: signed compatibility and actual per-click functional frames."""
from pathlib import Path
import sys,hashlib,json,math,re,ntpath
from oracle import Oracle,rgb_png
def need(v,msg):
 if not v:raise ValueError(msg)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def decode(text):
 def pairs(rows):
  d={}
  for k,v in rows:
   need(k not in d,'duplicate JSON key');d[k]=v
  return d
 return json.loads(text,object_pairs_hook=pairs,parse_constant=lambda x:(_ for _ in ()).throw(ValueError('nonfinite')))
def obj(p):return decode(p.read_text(encoding='utf-8-sig'))
def finite(x):return type(x) in (int,float) and math.isfinite(x)
def pid(x):return type(x) is int and x>0
def pinned_img(d,row,name):
 need(row['Name']==name and name==Path(name).name,'actual frame name')
 p=d/name;need(p.is_file() and not p.is_symlink() and sha(p)==row['SHA256'],'original native image hash');return p
def own(d,name,h,n,expected=None):
 r=obj(d/(name+'-image.json'));need(r['Passed'] is True and r['Stage']=='complete' and pid(r['PID']) and int(r['CreatedFileTime'])>0,'actual process identity')
 need(expected is None or r['PID']==expected,'process identity receipt join')
 need(r['ExpectedFileID']==r['ObservedFileID'] and re.fullmatch(r'[0-9a-f]{16}:[0-9a-f]{16}:[0-9a-f]{16}',r['ExpectedFileID']) and int(r['ExpectedFileID'].replace(':','')[16:],16)>0,'actual file identity')
 need(ntpath.normcase(ntpath.normpath(r['ExpectedFinalPath']))==ntpath.normcase(ntpath.normpath(r['ObservedFinalPath'])) and r['ExpectedSHA256']==r['ObservedSHA256']==h and r['ExpectedBytes']==r['ObservedBytes']==n,'actual pinned image bytes')
 return r['PID']
def functional(d,art,semantic):
 r=obj(d/'functional-driver.json');cl=obj(d/'functional-close.json');owner=r['PID'];handles=[r['orange'],r['cat']]
 need(r['status']=='ACTUAL_RELATIVE_FUNCTIONAL_DRIVER_PASS' and len(set(handles))==2 and all(map(pid,handles)) and cl=={'status':'ACTUAL_FUNCTIONAL_NORMAL_EXIT','PID':owner,'exit':0,'ownedRemaining':0},'functional driver and close')
 need(r['expectedSlots']==64 and r['actualFrames']==320 and r['idleSamples']==12 and r['idleElapsedMS']>=15000 and r['actualElapsedMS']>=64*2100,'functional counts and duration')
 f=d/'functional-frames';j=f/'journal.jsonl';need(sha(j)==r['journalSHA256'] and j.stat().st_size<500000,'actual journal pin')
 rows=[decode(x) for x in j.read_text(encoding='utf-8-sig').splitlines()]
 need(len(rows)==12+64*7,'all real journal rows');o=Oracle(art)
 idle_reference=[None,None]
 for i,row in enumerate(rows[:12]):
  sample,pet=divmod(i,2)
  need(row['Kind']=='idle' and row['Sample']==sample and row['Pet']==pet and row['PID']==owner and row['HWND']==handles[pet] and finite(row['AtMS']) and row['AtMS']>=sample*3000,'actual idle row')
  p=pinned_img(f,row,f'idle-{sample}-{pet}.png');rgb=rgb_png(p)
  need(0 in {q for q,_ in o.identify(p,pet)},'normal quiet idle art')
  if sample==0:idle_reference[pet]=rgb
  else:need(rgb==idle_reference[pet],'quiet idle visual instability')
 result=[];last_up=None
 for slot in range(64):
  pet,pose=o.expected_step(slot);v=rows[12+slot*7:12+(slot+1)*7];a,b,*frames=v
  need(all(r['Slot']==slot and r['Pet']==pet and r['PID']==owner and r['HWND']==handles[pet] for r in v) and a['Kind']=='down' and b['Kind']=='up' and a['Accepted'] is b['Accepted'] is True and a['Foreground']==b['Foreground'],'actual owned click pair')
  need(len(a['Cursor'])==2 and all(type(k) is int for k in a['Cursor']) and all(finite(r[k]) for r in (a,b) for k in ('BeginMS','EndMS')) and a['BeginMS']<=a['EndMS']<=b['BeginMS']<=b['EndMS'] and 90<=b['BeginMS']-a['BeginMS']<=250 and (last_up is None or a['BeginMS']-last_up>=2099),'relative actual click timing')
  last_up=b['EndMS'];seen=[];prev=-1
  for i,(row,due) in enumerate(zip(frames,(170,320,470,620,770))):
   start,end=row['CaptureStartMS'],row['CaptureEndMS'];need(row['Kind']=='frame' and row['Index']==i and row['DueMS']==due and finite(start) and finite(end) and prev<=start and due<=start<=end<=min(due+200,1250),'actual relative capture timing')
   prev=end;p=pinned_img(f,row,f'slot-{slot:02}-frame{i}.png');matches=o.identify(p,pet);need(any(q==pose for q,_ in matches),'actual frame lacks expected pose');seen.append(matches)
  unique=sum({q for q,_ in y}=={pose} for y in seen)
  if unique==0:
   need(slot in (38,39) and pose==20 and o.poses[pose]=='nod' and r['policy'][0]==0 and all((pose,0) in y for y in seen) and all(rgb_png(f/row['Name'])==o.frames[pet,pose,0] for row in frames),'nonunique pose other than exact reduced nod frame0')
   need(semantic[slot]['beforeNext']==pose and semantic[slot]['afterNext']==(pose+13)%48 and semantic[slot]['actualPose']==pose and semantic[slot]['frame']==0,'real owned native nod dispatch witness missing')
  result.append({'slot':slot,'pet':pet,'pose':pose,'name':o.poses[pose],'uniqueFrames':unique,'separateNativeStateProof':unique==0})
 need(len(set(f.glob('*.png')))==332,'exact actual functional PNG roster')
 uniqueSlots=sum(v['uniqueFrames']>0 for v in result)
 need(uniqueSlots>=62 and all(v['uniqueFrames']>0 or v['slot'] in (38,39) for v in result),'unexpected ambiguous actual action')
 return {'slots':64,'frames':320,'uniqueSlots':uniqueSlots,'uniqueEverySlot':uniqueSlots==64,'strictVisualHOLDIfNonunique':uniqueSlots!=64,'idleFrames':12,'quietIdlePixelExact':True,'actualElapsedMS':r['actualElapsedMS'],'results':result}
def validate_native_semantics(d,c):
 r=obj(d/'semantic-native.json');b=obj(d/'build-and-semantic.json')
 need(b['ordinaryExit']==b['productBuildExit']==b['nativeExit']==0 and b['productSHA256']==c['candidateSHA256'] and b['productBytes']==c['candidateBytes'] and b['nativeRawSHA256']==sha(d/'semantic-native.json') and b['ordinaryLogSHA256']==sha(d/'ordinary.jsonl') and b['nativeLogSHA256']==sha(d/'semantic-native.log'),'exact actual build and native log chain')
 need(r['complete'] is True and r['windowsRemaining']==0 and r['mode']=='B' and pid(r['pid']) and r['executableSHA256']==b['nativeSHA256'] and r['executableBytes']==b['nativeBytes'] and r['cursorBefore']==r['cursorAfter'] and r['foregroundBefore']==r['foregroundAfter'],'same actual semantic fixture ownership and cleanup')
 need(r['normal']['actualAnimatedAndAirborne'] is True and r['normal']['settled'] is True and r['suspend']['resumed'] is True and r['solo']['actualPaint'] is True and r['duet']['settled'] is True and r['hover']['actualHit'] is True,'actual original motion/wake regression')
 rows=r['solosSemantic'];events=r['events'];need(len(rows)==64 and len(r['ownedWindows'])==4,'full actual native dispatch roster')
 for slot,row in enumerate(rows):
  pet=slot%2;expected=(13+13*(slot//2))%48;after=(expected+13)%48;hwnd=r['ownedWindows'][pet+1];phase='semantic-%02d'%slot
  need(row=={'slot':slot,'pet':pet,'beforeNext':expected,'afterNext':after,'actualPose':expected,'frame':0,'HWND':hwnd,'PID':r['pid'],'reduced':True},'actual click state receipt')
  x=[e for e in events if e['Phase']==phase and e['Window']==hwnd and e['Message'] in (0x201,0x202)];need(len(x)==2 and [e['Message'] for e in x]==[0x201,0x202] and x[0]['Down']==pet and x[1]['Down']==-1 and x[1]['Running'] is True and x[1]['Reduced'] is True and x[1]['AtMS']-x[0]['AtMS']>=90 and x[1]['Pose' if pet==0 else 'PoseOne']==expected and x[1]['Frame' if pet==0 else 'FrameOne']==0 and x[1]['SoloNext' if pet==0 else 'SoloNextOne']==after,'actual WM_LBUTTONDOWN/UP transition on exact HWND')
 return rows
def review(d,art,binding):
 c=obj(binding);r=obj(d/'terminal.json');cl=obj(d/'cleanup.json');u=obj(d/'upgrade-pass.json');rec=obj(d/'recovery-pass.json');f=obj(d/'fresh-pass.json')
 old=c['previousSHA256'];new=c['candidateSHA256'];need(r['status']=='ACTUAL_SIGNED_UPGRADE_RECOVERY_FRESH_INSTALL_AND_FUNCTIONAL_DRIVER_PASS' and r['bindingSHA256']==sha(binding) and r['oldSHA256']==old and r['candidateSHA256']==new and r['envelopeSHA256']==c['envelopeSHA256'] and r['productionApproval'] is False and r['ownedRemaining']==0,'exact actual terminal')
 need(cl['hostedDisposable'] is True and cl['forced']==[] and cl['ownedRemaining']==0 and cl['cursorRestored'] is True,'normal owned cleanup')
 need(u['status']=='SIGNED_ACTUAL_OLD_TO_NEW_PASS' and u['oldExit']==u['helperExit']==u['newExit']==0 and u['normalClose'] is True and u['installedSHA256']==new and u['previousSHA256']==old and u['oldPrefsAfterClose']==u['newPrefsAfterClose'],'actual OTA and preference preservation')
 a=own(d,'old',old,c['previousBytes'],u['oldPID']);b=own(d,'helper',old,c['previousBytes'],u['helperPID']);z=own(d,'new',new,c['candidateBytes'],u['newPID']);need(len({a,b,z})==3,'distinct upgrade process identities')
 need(rec['status']=='ACTUAL_INTERRUPTED_RECOVERY_PASS' and rec['exit']==0 and rec['restoredSHA256']==old and rec['recoverySourceSHA256']==new and rec['prefsSHA256']==u['oldPrefsAfterClose'],'actual recovery')
 need(f['status']=='ACTUAL_FRESH_INSTALL_PASS' and f['installerExit']==f['appExit']==0 and f['initiallyEmpty'] is True and f['installedSHA256']==new and f['actualOwnedRemaining']==0,'actual empty profile install')
 own(d,'fresh',new,c['candidateBytes'],f['freshPID']);own(d,'functional',new,c['candidateBytes'],obj(d/'functional-driver.json')['PID'])
 # Independently hash files in the final actual isolated installation trees.
 up=d/'upgrade'/'PixelDuet';fr=d/'fresh'/'PixelDuet'
 need(sha(up/'PixelDuet.exe')==old and sha(fr/'PixelDuet.exe')==new and sha(up/'preferences.json')==u['oldPrefsAfterClose'] and sha(fr/'preferences.json')==f['freshPrefsSHA256'],'actual final file readback')
 need(not any((up/n).exists() for n in ('install-in-progress.json','pending.exe','pending.json')) and not (fr/'install-in-progress.json').exists(),'actual journal/pending retired')
 for pet in ('orange','cat'):
  need(rgb_png(d/f'before-{pet}.png')==rgb_png(d/f'after-{pet}.png'),'signed update preserved actual default preference art');rgb_png(d/f'fresh-{pet}.png')
 return {'status':'SIGNED_OTA_RECOVERY_FRESH_AND_64_NATIVE_ACTIONS_PASS','scope':'Exact original public Windows exe, old signed local apply path (not public feed switch); manual fresh install; actual default-art owner functional. Not CPU/WS, not human input, not production approval.','upgrade':u,'recovery':rec,'fresh':f,'functional':functional(d,art,validate_native_semantics(d,c)),'normalOwnedExit':True,'ownedRemaining':0}
if __name__=='__main__':
 d,art,c=map(Path,sys.argv[1:4])
 try:
  out=review(d,art,c);(d/'independent-review.json').write_text(json.dumps(out,indent=2,sort_keys=True));print(out['status'])
 except Exception as e:
  (d/'independent-review-HOLD.json').write_text(json.dumps({'status':'HOLD','reason':str(e)[:1000]}));raise
