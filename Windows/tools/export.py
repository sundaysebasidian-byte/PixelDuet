"""Rebuild the small deterministic Windows resources from the MIT-licensed Mac source."""
from pathlib import Path
import struct,zlib,re,sys,json
from functools import lru_cache
ROOT=Path(__file__).resolve().parents[2]; ART=ROOT/'Windows/art'
sys.path.insert(0,str(ROOT/'Tests/Art'))
import generate as a
source=(ROOT/'Sources/PixelDuet/Art/PetOutfit.swift').read_text(encoding='utf-8')
names=re.search(r'case (original,[^\n]+)', source).group(1).replace(' ','').split(',')
inks={key:[int(s[2:8],16) for s in re.findall(r'0x[0-9A-F]+',rows)]
      for key,rows in re.findall(r'let (\w+): \[UInt32\] = \[([^\]]+)\]',source)}
palette=[int(x[:6],16) for x in a.COLORS]; patches={}
for name, rows, ink in re.findall(r'let (\w+)\s*= Self\(\[([^\]]+)\],\s*(\[[^\]]+\]|\w+)\)',source):
    colors=inks[ink] if ink in inks else [int(s[2:8],16) for s in re.findall(r'0x[0-9A-F]+',ink)]
    text=re.findall(r'"([^"]+)"',rows); rows=[]
    for y,row in enumerate(text):
        for x,c in enumerate(row):
            if c=='.':continue
            rgb=colors[int(c)-1]
            if rgb not in palette:palette.append(rgb)
            rows.append((x,y,palette.index(rgb)))
    patches[name]=(max(map(len,text)),rows)
@lru_cache(None)
def frame(cat,pose,n):
    return a.sprite('cat' if cat else 'orange',pose,n),a.body_rect(cat,a.pose(pose,n,cat))
def dress(cat,look,pose,n):
    raw,(l,t,w,h)=frame(cat,pose,n); p=bytearray(raw);r=l+w-1;b=t+h-1
    def stamp(k,x,y,flip=False,behind=False):
        width,dots=patches[k]
        for dx,dy,c in dots:
            px=x+(width-1-dx if flip else dx); py=y+dy
            if 1<=px<31 and (1 if cat else 2)<=py<=26:
                i=py*32+px
                if p[i]==0 or (not behind and p[i]==(8 if cat else 3)):p[i]=c
    def center(k,dy):stamp(k,l+int((w-patches[k][0])/2),dy)
    def choose(o,c):return c if cat else o
    if look=='rail':center(choose('skipper','station'),t-4)
    if look=='winter':center(choose('glacier','berry'),b-2)
    if look=='field':
        k=choose('satchel','camera');x=r-patches[k][0]+2
        stamp(k,x,b-3)
        for i in range(min(5,h//2)):stamp(choose('tanStrap','grayStrap'),x-i,b-3-i)
    if look=='night':center(choose('comet','crescent'),t-4)
    if look=='polar':
        k=choose('prism','moth');stamp(k,l-patches[k][0]+2,t-1,behind=True);stamp(k,r-1,t-1,True,True)
    if look=='record':
        if cat:stamp('vinyl',l+(w-patches['vinyl'][0])//2+1,b-3)
        else:
            for x in range(l+3,r-2):stamp('headband',x,t-2)
            stamp('headphone',l-2,t-1);stamp('headphone',r-3,t-1,True)
    if look=='bloom':center(choose('daisy','clover'),t-(5 if cat else 3))
    if look=='chef':center(choose('toque','kerchief'),b-2 if cat else t-6)
    if look=='party':
        if cat:stamp('bow',r-patches['bow'][0]-2,t-2)
        else:center('cone',t-6)
    if look=='aviator':
        if cat:center('flight',t-4)
        else:
            for x in range(l+1,r):stamp('strap',x,t-1)
            stamp('lens',l+3,t-2);stamp('lens',r-6,t-2)
    return p
# Store one zlib block per 4-frame cycle. Runtime holds only the two current cycles.
atlas=bytearray(); offsets=[0]
for cat in (False,True):
 for look in names:
  for pose in a.POSES:
   atlas.extend(zlib.compress(b''.join(dress(cat,look,pose,n) for n in range(4)),9)); offsets.append(len(atlas))
scores=[]; src=(ROOT/'Sources/PixelDuet/Runtime/DuetScore.swift').read_text(encoding='utf-8')
for name,line in re.findall(r'\.init\("([^"]+)",\s*\[(.*?)\]\)',src):
    beats=[]
    for dur,orange,cat in re.findall(r'B\(([\d.]+),\s*C\(([^)]+)\),\s*C\(([^)]+)\)\)',line):
        def cue(text):
            pose,*args=text.split(','); pose=pose.strip('"')
            return {'pose':a.POSES.index(pose),'x':float(args[0]),'hop':float(args[1]) if len(args)>1 else 0}
        beats.append({'seconds':float(dur),'pets':[cue(orange),cue(cat)]})
    assert beats and len(beats)==line.count('B('),name
    scores.append({'name':name,'beats':beats})
assert len(scores)==42 and len(names)==11 and len(a.POSES)==48
menu=(ROOT/'Sources/PixelDuet/Desktop/PetWardrobeMenu.swift').read_text(encoding='utf-8')
labels={}
for k,line in re.findall(r'case \.(\w+): return ([^\n]+)',menu):
    both=re.findall(r'pick\("([^"]+)", "([^"]+)"\)',line)
    labels[k]=both[::-1] if len(both)==2 else both*2
ART.mkdir(exist_ok=True)
(ART/'atlas.bin').write_bytes(atlas)
(ART/'catalog.json').write_bytes((json.dumps(dict(poses=a.POSES,looks=names,palette=palette,labels=[labels[k] for k in names],offsets=offsets,scores=scores),separators=(',',':'),ensure_ascii=False)+'\n').encode('utf-8'))
# The native Windows linker reads the generated .rsrc object on Windows only.
from exe_icon import build as build_icon
build_icon()
