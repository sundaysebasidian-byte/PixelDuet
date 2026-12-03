"""Original geometric pixel puppets. Build with Python 3; preview PNGs use Pillow only."""
from pathlib import Path
from dataclasses import dataclass
import base64, itertools, textwrap
ROOT=Path(__file__).resolve().parents[2]
W,H=32,28
COLORS=['00000000','542F35FF','995340FF','D67B5CFF','E59578FF','FFD39AFF','251F30FF','764D6AFF','9B83D5FF','B9A4E4FF','F2D8FBFF','F6989CFF','A694D7FF','FAE6BEFF','77AABBFF','FFFFFFFF']
POSES=['idle','blink','walk','run','jump','land','sit','sleep','wake','happy','sad','curious','startled','wave','stretch','focus','hot','lowPower','celebrate','yawn']
class Canvas:
    def __init__(self): self.p=[0]*(W*H)
    def at(self,x,y,c):
        if 0<=x<W and 0<=y<H:self.p[y*W+x]=c
    def box(self,x,y,w,h,c):
        for j in range(y,y+h):
            for i in range(x,x+w):self.at(i,j,c)
    def line(self,x,y,x2,y2,c):
        dx=abs(x2-x); sx=1 if x<x2 else -1; dy=-abs(y2-y); sy=1 if y<y2 else -1; err=dx+dy
        while True:
            self.at(x,y,c)
            if x==x2 and y==y2:break
            e=2*err
            if e>=dy:err+=dy;x+=sx
            if e<=dx:err+=dx;y+=sy
@dataclass
class Stance:
    x:int=0; lift:int=0; dw:int=0; dh:int=0; feet:int=0; arms:int=0; tail:int=0; ears:int=0; face:str='open'; fx:str=''; look:int=0
def pose(name,f,cat):
    s=Stance(); A=lambda *k:k[f]
    if name=='idle':s.dh=A(0,1,1,0);s.tail=A(0,1,2,1)
    if name=='blink':s.face=A('open','half','closed','half');s.tail=A(1,0,0,1)
    if name=='walk':s.feet=A(1,2,3,4);s.lift=A(0,1,0,1);s.tail=A(1,3,2,0);s.arms=A(0,1,0,-1);s.look=1
    if name=='run':s.feet=A(5,1,6,3);s.dw=2;s.dh=-2;s.x=A(-1,0,1,0);s.lift=A(1,2,1,3);s.face='intent';s.tail=4;s.arms=-2
    if name=='jump':s.lift=A(0,3,6,3);s.dh=A(-2,1,0,1);s.dw=A(2,-1,-1,0);s.feet=7;s.arms=2;s.tail=3;s.face='round'
    if name=='land':s.dw=A(0,4,2,0);s.dh=A(0,-4,-2,-1);s.lift=A(2,0,0,0);s.feet=6;s.arms=-2;s.face=A('open','closed','half','open')
    if name=='sit':s.dh=-3;s.dw=1;s.feet=8;s.tail=A(4,4,3,4);s.face=A('open','open','half','open');s.arms=-1
    if name=='sleep':s.dh=-6;s.dw=3;s.feet=8;s.ears=-2;s.arms=-1;s.tail=5;s.face='closed';s.fx='sleep';s.dh+=A(0,0,1,0)
    if name=='wake':s.face=A('closed','half','round','open');s.dh=A(-4,-2,1,0);s.arms=A(-1,-1,2,0);s.tail=A(5,4,2,1);s.ears=A(-2,-1,1,0)
    if name=='happy':s.face='smile';s.lift=A(0,1,2,1);s.arms=1;s.ears=1;s.tail=A(1,2,3,2);s.fx='cheek'
    if name=='sad':s.face='sad';s.dh=-2;s.arms=-1;s.ears=-2;s.tail=5;s.fx='tear'
    if name=='curious':s.look=A(-1,-1,1,1);s.face='uneven';s.ears=2;s.arms=3;s.tail=A(2,1,0,1);s.x=A(0,-1,0,1)
    if name=='startled':s.face='startled';s.fx='surprise';s.lift=A(0,2,3,1);s.dh=1;s.dw=-1;s.arms=2;s.ears=1;s.tail=3;s.feet=7
    if name=='wave':s.arms=A(4,5,4,6);s.face=A('open','wink','open','wink');s.tail=A(1,2,2,1);s.look=1
    if name=='stretch':s.dw=A(1,2,4,2);s.dh=A(-1,-2,-4,-2);s.feet=5;s.arms=-2;s.tail=3;s.face='closed';s.ears=-1
    if name=='focus':s.face='intent';s.look=A(-1,0,1,0);s.arms=3;s.tail=0;s.fx='focus';s.ears=2
    if name=='hot':s.face='pant';s.fx='heat';s.dh=A(-2,-3,-2,-1);s.ears=-2;s.arms=-2;s.tail=5
    if name=='lowPower':s.face='half';s.fx='battery';s.feet=8;s.dh=A(-4,-4,-3,-4);s.ears=-1;s.arms=-1;s.tail=5
    if name=='celebrate':s.face=A('smile','wink','smile','closed');s.lift=A(0,2,3,1);s.fx='confetti';s.arms=2;s.feet=A(1,5,3,6);s.tail=A(3,2,1,2)
    if name=='yawn':s.face=A('half','yawn','yawn','closed');s.fx='breath';s.dh=A(-2,-1,0,-2);s.arms=3;s.tail=4;s.ears=-1
    return s
def eyes(c,x,y,face,look):
    for n in range(2):
        a=x+n*9+look; b=y+(1 if face=='uneven' and n==0 else 0)
        if face=='closed' or (face=='wink' and n==1):c.box(a,b+1,3,1,6)
        elif face=='smile':c.at(a,b+1,6);c.at(a+1,b,6);c.at(a+2,b+1,6)
        elif face in ('half','pant','sad'):c.box(a,b+1,2,1,6);c.at(a+(n if face=='sad' else 0),b+(0 if face=='sad' else 1),6)
        elif face=='intent':c.box(a,b,2,2,6);c.at(a+2-n*3,b-1,6)
        elif face=='startled':c.box(a,b-1,3,4,6);c.at(a,b-1,15)
        else:c.box(a,b,1 if face=='open' else 2,3,6)
    if face in ('pant','round','startled','yawn'):c.box(x+4+look,y+3,2,3 if face=='yawn' else 2,6)
    if face=='pant':c.box(x+4+look,y+5,2,1,11)
def sprite(kind,name,f):
    cat=kind=='cat';s=pose(name,f,cat);c=Canvas()
    edge,shade,base,light,shine=(7,12,8,9,10) if cat else (1,2,3,4,5)
    w=18+s.dw;h=(11 if cat else 12)+s.dh
    x=(32-w)//2+s.x-(1 if cat else 0);b=22-s.lift;y=b-h+1;mid=y+h//2
    if cat:
        # Narrow kinked tail is always behind the body, with clear space at full height.
        points=[[(x+w-1,b-2),(27,b-4),(28,b-9),(27,b-11)],[(x+w-1,b-2),(26,b-4),(27,b-9),(29,b-10)],[(x+w-1,b-2),(25,b-4),(25,b-10),(26,b-12)],[(x+w-1,b-3),(24,b-6),(24,b-12),(23,b-14)],[(x+w-1,b-2),(28,b-2),(30,b-4),(30,b-6)],[(x+w-1,b-1),(26,b),(28,b-1),(29,b-3)]][s.tail]
        if s.tail==0:
            c.box(x+w-1,b-2,5,2,base);c.box(x+w+3,b-7,2,7,base)
        else:
            for (ax,ay),(bx,by) in zip(points,points[1:]):
                for ox in range(2):c.line(ax+ox,ay,bx+ox,by,base)
    groups={0:[(0,3)]*4,1:[(-1,1),(0,3),(0,2),(1,3)],2:[(1,3),(0,1),(-1,3),(0,2)],3:[(1,3),(-1,2),(0,3),(-1,1)],4:[(-1,2),(0,3),(1,1),(1,3)],5:[(-3,1),(-2,2),(2,2),(3,1)],6:[(-2,2),(0,1),(1,1),(2,2)],7:[(-1,1),(0,2),(0,2),(1,1)],8:[(-1,1),(0,1),(0,1),(1,1)]}
    for j,(off,lh) in enumerate(groups[s.feet]):
        lx=x+(1,4,w-6,w-3)[j]
        for dx in range(2):c.line(lx+dx,b,lx+dx+off,b+lh,base)
    if not cat:
        ax=x-3; az=x+w+2; elevation={-2:1,-1:3,0:1,1:-1,2:-3,3:2,4:-3,5:-4,6:-2}[s.arms]
        for side in (0,1):
            px,ox=(x,ax) if side==0 else (x+w-1,az)
            ry=mid+(1 if s.arms>=3 and side==0 else elevation)
            c.line(px,mid+1,ox,ry+1,base);c.box(min(ox,px),ry,abs(ox-px)+1,3,base)
            if side and s.arms>=4:c.box(ox+(1 if s.arms==5 else -1),ry-2,2,2,light)
    c.box(x,y,w,h,base)
    if cat:
        for n in (0,1):
            ex=x if n==0 else x+w-3;eh=(3 if n==0 else 3)+s.ears
            if s.ears==2 and n==1:eh=2
            c.box(ex,y-eh+2,3,max(1,eh-1),base)
            c.box(ex+(0 if n==0 else 1),y-eh,2,eh+1,base)
        if s.arms>=3:
            cx=x+w-1;cy=mid-(s.arms%3);c.box(cx,cy,3,3,shade);c.box(cx+1,cy-1,2,2,light)
        elif s.arms==2:
            for cx in (x-1,x+w-1):c.box(cx,mid-1,2,2,light)
    ey=y+max(2,h//3-1);ex=x+(w-11)//2;eyes(c,ex,ey,s.face,s.look)
    fx=s.fx
    if fx=='cheek':c.box(ex-2,ey+3,2,1,11);c.box(ex+8,ey+3,2,1,11)
    if fx=='tear':c.box(ex+7,ey+2+f//2,1,2,14);c.at(ex+7,ey+4+f//2,15)
    if fx=='sleep':
        a=19+f;b2=y-3-f;c.box(a,b2,3,1,12);c.at(a+1,b2+1,12);c.box(a,b2+2,3,1,12)
    if fx=='surprise':c.box(3,5-f%2,1,3,13);c.at(3,9-f%2,13)
    if fx=='focus':c.box(24,6+f%2,3,1,13);c.at(25,5+f%2,13)
    if fx=='heat':c.box(5+f%2,4+f%3,1,3,11);c.at(6+f%2,3+f%3,11);c.box(22,3+f%2,1,2,11);c.box(x+w-2,ey+2,1,2,14)
    if fx=='battery':
        c.box(22,5,6,3,12);c.box(23,6,4,1,0);c.at(23,6,11);c.at(28,6,12)
        if f==3:c.at(25,4,12)
    if fx=='confetti':
        for ax,ay,co in [(3,6,9),(24,4,13),(28,13,11),(7,3,14)]:c.box(ax+f%2,ay+(f*2)%5,1+(f%2),1,co)
    if fx=='breath' and f in (1,2):c.box(x+w+1,mid+1,2,1,10);c.at(x+w+3,mid,10)
    return bytes(c.p)
def make_data():
    raw=[];offs=[];unique={};slots=[]
    for kind,name,f in itertools.product(('orange','cat'),POSES,range(4)):
        p=sprite(kind,name,f)
        if p in unique:
            slots.append(unique[p]);continue
        slots.append(len(offs));unique[p]=slots[-1];offs.append(len(raw))
        for val,group in itertools.groupby(p):
            size=len(list(group))
            while size:
                n=min(16,size);raw.append((n-1)<<4|val);size-=n
    offs.append(len(raw));return bytes(raw),offs,slots
def hit_bounds(kind):
    # Pixel bounds in the 2x displayed sprite, from its centre in scene coordinates.
    # Union over all poses avoids resizing system input windows at animation frequency.
    occupied=set()
    for pose,f in itertools.product(POSES,range(4)):
        occupied.update(i for i,p in enumerate(sprite(kind,pose,f)) if p)
    x=[i%W for i in occupied];y=[i//W for i in occupied]
    pad=1
    left=max(0,min(x)-pad);right=min(W,max(x)+1+pad)
    top=max(0,min(y)-pad);bottom=min(H,max(y)+1+pad)
    return (2*left-W,H-2*bottom,2*(right-left),2*(bottom-top))
def generated():
    raw,ofs,slots=make_data()
    colors=', '.join('0x'+x for x in COLORS)
    bounds=', '.join('CGRect(x:%d,y:%d,width:%d,height:%d)'%hit_bounds(k) for k in ('orange','cat'))
    blob='\n'.join(textwrap.wrap(base64.b64encode(raw).decode(),100))
    return '// Generated from Tests/Art/generate.py. Do not hand-edit.\nimport Foundation\n\nenum PetSpritePixels {\n    static let width = 32, height = 28\n    static let poses = ['+', '.join('"'+x+'"' for x in POSES)+']\n    static let colors: [UInt32] = ['+colors+']\n    static let hitBounds = ['+bounds+']\n    static let slots: [UInt8] = ['+', '.join(str(v) for v in slots)+']\n    static let offsets: [Int] = ['+', '.join(str(v) for v in ofs)+']\n    static let runs = Data(base64Encoded: """\n'+blob+'\n""", options: .ignoreUnknownCharacters)!\n}\n'
if __name__=='__main__':
    (ROOT/'Sources/PixelDuet/Art/PetSpritePixels.swift').write_text(generated())
