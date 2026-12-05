"""Generate an x64 COFF icon resource, including shell/Start/shortcut artwork.
All bytes are derived from the project's original MIT pixel art; no SDK or PIL required.
The resource tree is RT_ICON/RT_GROUP_ICON -> resource ID -> neutral language.
"""
from pathlib import Path
from struct import pack,pack_into
import sys
HERE=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(HERE.parent/'Tests'/'Art'))
import generate as a
def bitmap(size):
    rgba=[int(c[:6],16) for c in a.COLORS]
    raw=a.sprite('orange','wave',1); stride=((size+31)//32)*4
    pixels=bytearray();mask=bytearray(stride*size)
    for y in range(size):
        for x in range(size):
            sx=x*32//size;sy=(size-1-y)*32//size-2;v=raw[sy*32+sx] if 0<=sy<28 else 0
            pixels.extend(pack('<I',0xff000000|rgba[v] if v else 0))
            if not v:mask[y*stride+x//8]|=128>>(x%8)
    return pack('<IiiHHIIIIII',40,size,size*2,1,32,0,len(pixels),0,0,0,0)+pixels+mask
def build():
    sizes=(16,32,48);icons={i+1:bitmap(s) for i,s in enumerate(sizes)}
    group=pack('<HHH',0,1,len(sizes))+b''.join(pack('<BBBBHHIH',s,s,0,0,1,32,len(icons[i]),i) for i,s in enumerate(sizes,1))
    tree={3:{i:{0:b} for i,b in icons.items()},14:{1:{0:group}}}
    blob=bytearray(); leaves=[]
    def directory(node):
        at=len(blob);blob.extend(pack('<IIHHHH',0,0,0,0,0,len(node))+b'\0'*(8*len(node)))
        for i,(k,v) in enumerate(sorted(node.items())):
            if isinstance(v,dict):sub=directory(v)|0x80000000
            else:sub=len(blob);blob.extend(bytes(16));leaves.append((sub,v))
            pack_into('<II',blob,at+16+8*i,k,sub)
        return at
    directory(tree); rel=[]
    for leaf,data in leaves:
        blob.extend(bytes(-len(blob)%4));pack_into('<IIII',blob,leaf,len(blob),len(data),0,0)
        blob.extend(data);rel.append(pack('<IIH',leaf,0,3))
    syms=pack('<8sIhHBB',b'.rsrc',0,1,0,3,0)
    ps=60+len(blob)+10*len(rel)
    head=pack('<HHIIIHH',0x8664,1,0,ps,1,0,0)
    sect=pack('<8sIIIIIIHHI',b'.rsrc',0,0,len(blob),60,60+len(blob),0,len(rel),0,0x40300040)
    (HERE/'art_windows_amd64.syso').write_bytes(head+sect+blob+b''.join(rel)+syms+pack('<I',4))
if __name__=='__main__':build()
