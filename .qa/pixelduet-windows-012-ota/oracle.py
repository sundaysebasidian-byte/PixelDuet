"""Strict full-pixel Windows client oracle at admitted 96-DPI 2x geometry."""
from pathlib import Path
from collections import defaultdict
import hashlib,json,struct,zlib
ATLAS_SHA="8e49dbf60b09a9c7bffb70da7ca86c411a5c06ecd971f492efa958ba954e025d"
CAT_SHA="ee19bc16374f8c3875aa40e2f8abc1fbbbd385f8e1712370453f0de70874a37f"
def need(v,msg):
    if not v:raise ValueError(msg)
def sha(b):return hashlib.sha256(b).hexdigest()
def uncompress(data,n):
    d=zlib.decompressobj();q=d.decompress(data,n+1)
    need(len(q)==n and d.eof and not d.unconsumed_tail and not d.unused_data,"invalid bounded zlib payload")
    return q
def paeth(a,b,c):
    p=a+b-c;pa=abs(p-a);pb=abs(p-b);pc=abs(p-c)
    return a if pa<=pb and pa<=pc else b if pb<=pc else c
def rgb_png(p):
    need(p.is_file() and not p.is_symlink() and 0<p.stat().st_size<1024*1024,"PNG not bounded")
    data=p.read_bytes();need(data[:8]==b"\x89PNG\r\n\x1a\n","bad PNG signature")
    i=8;size=None;raw=[];done=False
    while i<len(data):
        need(i+12<=len(data),"truncated PNG chunk")
        n=struct.unpack_from(">I",data,i)[0];k=data[i+4:i+8];need(i+12+n<=len(data),"truncated PNG chunk payload")
        val=data[i+8:i+8+n];crc=struct.unpack_from(">I",data,i+8+n)[0];need(zlib.crc32(k+val)&0xffffffff==crc,"PNG CRC");i+=12+n
        if k==b"IHDR":
            need(size is None and n==13 and i==33,"PNG IHDR")
            w,h,bd,col,c,f,inter=struct.unpack(">IIBBBBB",val)
            need((w,h)==(64,56) and bd==8 and col in (2,6) and c==f==inter==0,"exact 64x56 RGB(A) client image")
            size=(w,h,3 if col==2 else 4)
        elif k==b"IDAT":
            need(size is not None and not done,"PNG IDAT order");raw.append(val)
        elif k==b"IEND":
            need(size is not None and raw and n==0 and i==len(data),"PNG terminal");done=True;break
        else:need(k[0]&32!=0 and k!=b"tRNS","unknown critical or transparent PNG")
    need(done,"PNG terminal missing")
    w,h,ch=size;stride=w*ch;filtered=uncompress(b"".join(raw),h*(stride+1));prev=bytearray(stride);out=bytearray()
    for y in range(h):
        f=filtered[y*(stride+1)];need(f<=4,"PNG row filter")
        row=bytearray(filtered[y*(stride+1)+1:(y+1)*(stride+1)])
        for x in range(stride):
            a=row[x-ch] if x>=ch else 0;b=prev[x];c=prev[x-ch] if x>=ch else 0
            if f:row[x]=(row[x]+(a if f==1 else b if f==2 else (a+b)//2 if f==3 else paeth(a,b,c)))&255
        for x in range(0,stride,ch):
            if ch==4:need(row[x+3]==255,"nonopaque native client PNG")
            out.extend(row[x:x+3])
        prev=row
    return bytes(out)
class Oracle:
    def __init__(self,root):
        root=Path(root);atlas=(root/"atlas.bin").read_bytes();cbytes=(root/"catalog.json").read_bytes()
        need(sha(atlas)==ATLAS_SHA and sha(cbytes)==CAT_SHA,"exact approved embedded art")
        c=json.loads(cbytes);self.poses=c["poses"];self.looks=c["looks"];pal=c["palette"];offs=c["offsets"]
        need(len(self.poses)==48 and len(self.looks)==11 and len(offs)==2*11*48+1 and offs[0]==0 and offs[-1]==len(atlas),"catalog geometry")
        need(all(type(a) is int and a<b for a,b in zip(offs,offs[1:])),"atlas boundaries")
        self.by_pixel=[defaultdict(list),defaultdict(list)];self.frames={}
        for pet in range(2):
            for pose in range(48):
                i=(pet*len(self.looks))*48+pose;pixels=uncompress(atlas[offs[i]:offs[i+1]],4*32*28)
                for f in range(4):
                    src=pixels[f*32*28:(f+1)*32*28];res=bytearray()
                    for y in range(28):
                        row=bytearray()
                        for v in src[y*32:(y+1)*32]:
                            need(v<len(pal),"palette index");c=0xff00ff if v==0 else pal[v]
                            row.extend(bytes([(c>>16)&255,(c>>8)&255,c&255])*2)
                        res.extend(row);res.extend(row)
                    b=bytes(res);self.by_pixel[pet][b].append((pose,f));self.frames[pet,pose,f]=b
        need(len(self.frames)==384,"exact full original-art frame roster")
    def expected_step(self,slot):
        need(type(slot) is int and 0<=slot<64,"slot");return slot%2,(13+13*(slot//2))%48
    def identify(self,path,pet):
        found=self.by_pixel[pet].get(rgb_png(Path(path)));need(found is not None,"native full pixels not exact source frame");return list(found)
    def validate(self,paths,pet,pose):
        need(len(paths)==2,"two actual frames")
        matches=[self.identify(x,pet) for x in paths]
        need(all(any(p==pose for p,_ in y) for y in matches),"native frame does not include expected pose")
        need(any({p for p,_ in y}=={pose} for y in matches),"neither actual frame identifies expected pose uniquely")
        return matches
