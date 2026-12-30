"""Exact owner-only schedule reduction from official xperf dump; no non-owner names/commands exported."""
import argparse,csv,decimal,hashlib,json,math,re,sys,ntpath
from pathlib import Path
D=decimal.Decimal
def need(x,m):
 if not x:raise ValueError(m)
def obj(p):return json.loads(p.read_text(encoding='utf-8-sig'))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def canon(s):return re.sub('[^a-z0-9]','',s.casefold())
def timestamp(v):
 n=D(v.strip());need(n.is_finite() and n>=0,'timestamp');return float(n)
def intid(v):
 v=v.strip();need(re.fullmatch(r'(?:0x[0-9a-fA-F]+|[0-9]+)',v),'thread or CPU integer');return int(v,16 if v.lower().startswith('0x')else 10)
def belongs(v,pid):
 m=re.fullmatch(r'(.+?)\s*\(\s*(\d+)\s*\)',v.strip())
 if not m or int(m[2])!=pid:return False
 need(ntpath.basename(m[1].strip()).casefold() in ('pixelduet.exe','pixelduet'),'owned PID image name differs')
 return True
def col(h,*accepted):
 xs=[i for i,x in enumerate(h)if x in accepted];need(len(xs)==1,'unrecognized or ambiguous actual xperf header: '+str(accepted));return xs[0]
def extract(path,pid):
 headers={};switch=[];starts=[];ends=[];events=0
 with path.open('r',encoding='cp1252',errors='strict',newline='')as f:
  for row in csv.reader(f):
   if len(row)<2:continue
   tag=canon(row[0]);h=list(map(canon,row))
   if h[1] in ('timestamp','time'):headers[tag]=h;continue
   if tag not in ('cswitch','pstart','pend','processstart','processend'):continue
   if tag not in headers:continue
   head=headers[tag];need(len(row)>1,'short xperf event')
   if tag=='cswitch':
    newp=col(head,'newprocessnamepid','newprocesspid');oldp=col(head,'oldprocessnamepid','oldprocesspid')
    new=belongs(row[newp],pid);old=belongs(row[oldp],pid)
    if not new and not old:continue
    nt=col(head,'newtid','newthreadid');ot=col(head,'oldtid','oldthreadid');cpu=col(head,'cpu','processornumber','processor')
    switch.append([timestamp(row[1]),intid(row[cpu]),intid(row[ot]) if old else 0,intid(row[nt]) if new else 0])
   else:
    pp=col(head,'processnamepid','processpid','processname')
    if belongs(row[pp],pid):
     (starts if tag in ('pstart','processstart')else ends).append(timestamp(row[1]))
 need(len(starts)==len(ends)==1 and starts[0]<ends[0] and switch,'one exact process lifecycle and owned context switches')
 return {'PID':pid,'processStartUS':starts[0],'processEndUS':ends[0],'headers':{k:headers[k]for k in ('cswitch','pstart','pend','processstart','processend') if k in headers},'switches':switch}
def intervals(t):
 rows=t['switches'];need(type(rows)is list and 0<len(rows)<2000000,'bounded owned context switch rows')
 lo=t['processStartUS'];hi=t['processEndUS'];percpu={};segments=[];active={}
 for row in rows:
  need(len(row)==4 and type(row[1])is type(row[2])is type(row[3])is int and 0<=row[1]<1024 and (row[2]!=0 or row[3]!=0),'owned row')
  stamp,cpu,old,new=row;need(type(stamp)in(int,float)and math.isfinite(stamp)and lo<=stamp<=hi+1000 and old>=0 and new>=0,'owned trace timestamp/TID')
  percpu.setdefault(cpu,[]).append((stamp,old,new))
 for cpu,events in percpu.items():
  last=-1;now=None
  for stamp,old,new in events:
   need(stamp>=last,'CPU event order inverted')
   last=stamp
   if old:
    need(now is not None and old==now[0],'missing/incorrect owned switch-in')
    segments.append((now[1],stamp,old,cpu));now=None
   else:need(now is None,'unmatched prior owned CPU occupancy')
   if new:
    need(now is None,'two owned threads on same CPU');now=(new,stamp)
  need(now is None,'unclosed owned switch-out')
 perthread={}
 for a,b,tid,cpu in segments:perthread.setdefault(tid,[]).append((a,b,cpu))
 for tid,x in perthread.items():
  x.sort()
  need(all(a[1]<=b[0] for a,b in zip(x,x[1:])),'same owned thread simultaneously scheduled on multiple cores')
 need(segments and sum(b-a for a,b,_,_ in segments)>0,'positive scheduled occupancy')
 return segments
def metrics(t,rd):
 r=obj(rd/'run.json');pr=obj(rd/'run-process.json');ph=obj(rd/'active/phase.json');s=ph['Samples'];need(t['PID']==r['PID']==pr['PID'] and r['Completed']is True and r['ExitFileTime']is not None,'held owner lifecycle')
 life=(int(r['ExitFileTime'])-int(r['CreatedFileTime']))/10
 need(life>80000000 and abs((t['processEndUS']-t['processStartUS'])-life)<=150000,'actual trace lifetime and time units differ')
 freq=pr['QPCFrequency'];need(type(freq)is int and freq>0 and freq==ph['QPCFrequency'],'QPC frequency changed')
 before,after=pr['CreateQPCBefore'],pr['CreateQPCAfter'];sb,sa=ph['StartQPCBefore'],ph['StartQPCAfter']
 need(all(type(x)is int and x>0 for x in (before,after,sb,sa))and before<=after<sb<=sa and (after-before)/freq<=.25 and (sa-sb)/freq<=.005,'actual QPC creation/phase bracket invalid')
 anchor=t['processStartUS'];startlo=anchor+(sb-after)*1e6/freq+s[0]['AtMS']*1000;starthi=anchor+(sa-before)*1e6/freq+s[0]['AtMS']*1000
 endlo=anchor+(sb-after)*1e6/freq+s[-1]['AtMS']*1000;endhi=anchor+(sa-before)*1e6/freq+s[-1]['AtMS']*1000
 need(anchor<startlo<=starthi<endlo<=endhi<t['processEndUS'] and abs((endlo-startlo)/1000-80000)<=250,'exact active QPC-bounded interval')
 ints=intervals(t)
 def acc(x,y):return sum(max(0,min(b,y)-max(a,x))for a,b,_,_ in ints)
 lower=acc(starthi,endlo);upper=acc(startlo,endhi);duration=(s[-1]['AtMS']-s[0]['AtMS'])/1000
 need(0<lower<=upper and upper/(duration*1e6)<64,'invalid active occupancy')
 return {'PID':r['PID'],'CreatedFileTime':r['CreatedFileTime'],'traceLifetimeUS':t['processEndUS']-t['processStartUS'],'ownedSwitchRows':len(t['switches']),'scheduleSegments':len(ints),'uniqueThreads':len({x[2]for x in ints}),'actualActiveSeconds':duration,'startRangeUS':[startlo,starthi],'endRangeUS':[endlo,endhi],'scheduledActiveLowerMS':lower/1000,'scheduledActiveUpperMS':upper/1000,'scheduledLowerCoreMSPerSecond':lower/1000/duration,'scheduledUpperCoreMSPerSecond':upper/1000/duration,'scheduledLifetimeMS':sum(b-a for a,b,_,_ in ints)/1000,'CPUtimeCoreMSPerSecond':(s[-1]['CPUTicks']-s[0]['CPUTicks'])/10000/duration,'cyclesPerSecond':(s[-1]['ProcessCycles']-s[0]['ProcessCycles'])/duration}
def main():
 a=argparse.ArgumentParser();a.add_argument('--dump',type=Path,required=True);a.add_argument('--run',type=Path,required=True);x=a.parse_args();r=obj(x.run/'run.json');t=extract(x.dump,r['PID']);m=metrics(t,x.run)
 for name,v in [('owned-switches.json',t),('scheduled-intervals.json',m)]:
  with (x.run/name).open('x')as f:json.dump(v,f,indent=2);f.write('\n')
 print(json.dumps(m))
if __name__=='__main__':main()
