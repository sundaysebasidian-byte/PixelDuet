"""Closed actual native render reducer. Whole-app matrix remains independent."""
from pathlib import Path
import json,sys,hashlib,math
def need(x,m):
    if not x:raise ValueError(m)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def obj(p):
    return json.loads(p.read_text(encoding='utf-8-sig'))
def unique_pairs(pairs):
    out={}
    for k,v in pairs:
        need(k not in out,'duplicate row key')
        out[k]=v
    return out
def main(root,contract,output):
    c=obj(contract);r=c['render'];base=root.parent
    builds={}
    for label in ('A','B'):
        f=root/('probe-build-'+label+'.json');x=obj(f)
        b=base/label/'build.json'
        need(x['label']==label and x['testBuildExit']==0 and x['sourceSHA256']==r['qaSourceSHA256'],'native QA source/build receipt')
        need(x['productSHA256']==obj(b)['productionSHA256'] and x['ordinaryBuildReceiptSHA256']==sha(b),'same exact production projection')
        exe=root/('probe-'+label+'.exe')
        need(exe.stat().st_size==x['testExeBytes'] and sha(exe)==x['testExeSHA256'],'test binary readback')
        p=root/('pixels-'+label+'.log');pr=obj(root/('pixels-'+label+'.json'))
        text=p.read_text(encoding='utf-8-sig')
        need(pr['exit']==0 and pr['testExeSHA256']==x['testExeSHA256'] and pr['logSHA256']==sha(p),'pixel probe receipt')
        need(text.count('NATIVE_PAINT_COMPLETE frames=4224 pixels=15138816 owned_hidden=2')==1 and '--- PASS: TestOwnedNativePaintEverySprite' in text and '\nPASS' in text,'actual exhaustive native pixels')
        builds[label]={'sha':x['testExeSHA256'],'pixels':sha(p)}
    sequence=r['sequence'];samples=[]
    for i,label in enumerate(sequence):
        log=root/(f'run-{i}-{label}.log')
        meta=obj(root/(f'run-{i}-{label}.json'))
        need(meta['index']==i and meta['label']==label and meta['exit']==0 and meta['testExeSHA256']==builds[label]['sha'] and meta['logSHA256']==sha(log),'actual ordered test binary receipt')
        text=log.read_text(encoding='utf-8-sig')
        need('--- PASS: TestOwnedNativePaintCounters' in text and '\nPASS' in text,'native counter test terminal')
        rows=[]
        for l in text.splitlines():
            if l.startswith('PIXELDUET_NATIVE_PAINT '):
                x=json.loads(l[len('PIXELDUET_NATIVE_PAINT '):],object_pairs_hook=unique_pairs)
                rows.append(x)
        need(len(rows)==2 and [x['profile'] for x in rows]==list(r['profiles']),'exact native profile roster')
        for x in rows:
            y=r['profiles'][x['profile']]
            need(x['paints']==y['paints'] and x['transition_batches']==y['transition_batches'] and x['owned_hidden']==2 and x['pixel_check_after'] is True,'workload or owner mismatch')
            for k in ('thread_cpu_100ns','process_cpu_100ns','thread_cycles','process_cycles','wall_ns','total_alloc_bytes'):
                need(type(x[k]) is int and x[k]>=0 and (x[k]>0 or k in ('thread_cpu_100ns','process_cpu_100ns','total_alloc_bytes')),k)
        samples.append({'index':i,'label':label,'rows':rows,'logSHA256':sha(log)})
    profiles={}
    metrics=('thread_cpu_100ns','process_cpu_100ns','thread_cycles','process_cycles','wall_ns','total_alloc_bytes')
    for j,profile in enumerate(r['profiles']):
        summary={}
        for k in metrics:
            a=[x['rows'][j][k] for x in samples]
            aa_drift=abs(a[1]-a[0])
            # Previously actual Windows coarse quantum; report it, never
            # convert cycles to CPU time. This is a conservative effect flag,
            # not a statistical confidence interval or full-app admission.
            quantum=math.gcd(*[x for x in a if x>0]) if any(a) else 0
            detect=max(aa_drift,quantum,156250) if k.endswith('cpu_100ns') else aa_drift
            ab=a[2]-a[3];ba=a[5]-a[4]
            summary[k]={'ordered':a,'AA_drift':aa_drift,'observed_gcd':quantum,'effect_floor':detect,
               'AB_ratio':a[3]/a[2] if a[2] else None,'BA_ratio':a[4]/a[5] if a[5] else None,
               'both_lower_beyond_observed_AA_and_quantum':min(ab,ba)>detect}
        profiles[profile]=summary
    report={'status':'ACTUAL_CONTROLLED_NATIVE_RENDER_AND_PIXEL_COMPLETE','productionApproval':False,'wholeApplicationPerformanceApproval':False,
      'exactPixelFramesEach':4224,'exactPixelCountEach':15138816,'sequence':sequence,'builds':builds,'samples':samples,'profiles':profiles,
      'scope':'Controlled actual rendering + pose decode at accelerated density. CPU time, cycles, allocations and wall measured separately. Both-direction effect flags descriptive against observed A/A and counter granularity, not general desktop percentage.'}
    with output.open('x',encoding='utf-8') as f:json.dump(report,f,indent=2);f.write('\n')
    print(json.dumps({k:v for k,v in report.items() if k!='samples'},indent=2))
if __name__=='__main__':main(Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[3]))
