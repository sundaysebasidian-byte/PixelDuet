import json, pathlib, statistics, sys
root=pathlib.Path(sys.argv[1]); rows=[]
for i,tag in enumerate(('old','new','new','old','new','old','old','new'),1):
    d=json.loads((root/f'{i:02d}-{tag}.json').read_text())
    assert set(d)=={'quiet','active'}
    for mode in d:
        r=d[mode];assert 23.9<=r['elapsed']<25.5 and len(r['footprintBytes'])==24 and all(x>0 for x in r['footprintBytes'])
        assert r['cpuSeconds']>=0 and abs(r['cpuPercentOfOneCore']-100*r['cpuSeconds']/r['elapsed'])<1e-6
        assert r['explicitActions']==(12 if mode=='active' else 0)
        assert r['completedFrames']>=24 if mode=='active' else r['completedFrames']>=0
        rows.append({'trial':i,'revision':tag,'mode':mode,'CPU':r['cpuPercentOfOneCore'],'memoryMedianBytes':statistics.median(r['footprintBytes']),'memoryPeakBytes':max(r['footprintBytes']),'frames':r['completedFrames']})
report={}
for m in ('quiet','active'):
    def med(tag,key):return statistics.median([x[key] for x in rows if x['mode']==m and x['revision']==tag])
    report[m]={}
    for key in ('CPU','memoryMedianBytes','memoryPeakBytes','frames'):
        before=med('old',key);after=med('new',key); report[m][key]={'before':before,'after':after,'reductionPercent':100*(before-after)/before if before else None}
    before=med('old','frames');after=med('new','frames');report[m]['frameComparable']=abs(after-before)<=max(4,.10*before)
report['scope']='same native DesktopApp probe, process CPU / macOS phys_footprint, separate quiet/active, 4 fresh processes per revision, sorted medians; does not include WindowServer; actual same-mode frame comparability only'
report['rows']=rows
(root/'comparison.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
