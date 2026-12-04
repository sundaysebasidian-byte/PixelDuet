"""Offline, deterministic coverage; preview/contact sheets optional: --preview."""
import itertools,sys,unittest
from pathlib import Path
from generate import ROOT,H,W,COLORS,sprite,POSES,make_data,generated,hit_bounds
KINDS=('orange','cat')
class ArtTests(unittest.TestCase):
    def test_release_matches_generator(self):
        self.assertEqual((ROOT/'Sources/PixelDuet/Art/PetSpritePixels.swift').read_text(),generated())
    def test_rle_roundtrip_all_visible(self):
        raw,ofs,slots=make_data()
        self.assertEqual(len(slots),2*len(POSES)*4)
        self.assertEqual(len(ofs),len(set(slots))+1)
        self.assertLess(len(set(slots)),len(slots))
        for i,(kind,pose,f) in enumerate(itertools.product(KINDS,POSES,range(4))):
            indices=bytes(itertools.chain.from_iterable([v&15]*((v>>4)+1) for v in raw[ofs[slots[i]]:ofs[slots[i]+1]]))
            self.assertEqual(len(indices),W*H);self.assertEqual(indices,sprite(kind,pose,f));self.assertGreater(sum(bool(c) for c in indices),60)
            self.assertIn(0,indices)
    def test_meaningful_groups(self):
        for kind in KINDS:
            groups=[tuple(sprite(kind,p,f) for f in range(4)) for p in POSES]
            self.assertEqual(len(set(groups)),len(POSES))
            for p,frames in zip(POSES,groups):self.assertGreaterEqual(len(set(frames)),2,(kind,p))
    def test_motion_and_framing_contract(self):
        txt=(ROOT/'Sources/PixelDuet/Art/PetSpriteArt.swift').read_text()
        import re
        still=list(map(int,re.search(r'stillFrames = \[([\d,]+)\]',txt)[1].split(',')))
        self.assertEqual(len(still),len(POSES))
        for kind,p,f in itertools.product(KINDS,POSES,range(4)):
            flat=sprite(kind,p,f);self.assertEqual(set(flat[:W]+flat[-W:]),{0},(kind,p,f))
            self.assertEqual(set(flat[::W]),{0},(kind,p,f))
            self.assertTrue(0<=still[POSES.index(p)]<4)
        self.assertIn('reducedMotion ? stillFrames[a] : frame & 3',txt)
    def test_every_visible_pixel_is_inside_its_stable_click_target(self):
        for k in KINDS:
            left,bottom,width,height=hit_bounds(k)
            self.assertLessEqual(width,2*W);self.assertLessEqual(height,2*H)
            for pose,f in itertools.product(POSES,range(4)):
                for i,c in enumerate(sprite(k,pose,f)):
                    if not c:continue
                    x=2*(i%W)-W;y=H-2*(i//W+1)
                    self.assertTrue(left<=x and x+2<=left+width and bottom<=y and y+2<=bottom+height,(k,pose,f,x,y))
    def test_legacy_frames_match_the_010_art(self):
        import hashlib
        original=b''.join(sprite(k,p,f) for k,p,f in itertools.product(KINDS,POSES[:20],range(4)))
        self.assertEqual(hashlib.sha256(original).hexdigest(),'6252323003018dfff57018cb0b30877c2117794dd21ef9edee8c0aea24071934')
    def test_flat_resting_identity(self):
        for kind,k in [('orange',3),('cat',8)]:
            p=sprite(kind,'idle',0)
            self.assertEqual(set(p),{0,6,k})
            self.assertGreater(p.count(k),170)
def previews():
    from PIL import Image,ImageDraw
    out=ROOT/'Tests/Art';cols=[tuple(bytes.fromhex(v)) for v in COLORS]
    def frame(kind,pose,f,scale):
        im=Image.new('RGBA',(W,H));im.putdata([cols[v] for v in sprite(kind,pose,f)])
        return im.resize((W*scale,H*scale),Image.Resampling.NEAREST)
    im=Image.new('RGB',(708,20+len(POSES)*58),(34,32,41));d=ImageDraw.Draw(im)
    d.text((104,4),'ORANGE   /   four-frame cycle',fill='white');d.text((415,4),'LAVENDER   /   four-frame cycle',fill='white')
    for j,p in enumerate(POSES):
        y=20+j*58
        if j%2:d.rectangle((0,y,707,y+57),fill=(39,37,46))
        d.text((8,y+23),p,fill=(235,224,216))
        for k,kind in enumerate(KINDS):
            for f in range(4):
                fr=frame(kind,p,f,2);im.paste(fr,(93+k*310+f*70,y),fr)
    im.save(out/'contact-sheet.png',optimize=True)
    pair=Image.new('RGB',(352,140),(27,25,32))
    for k,kind in enumerate(KINDS):
        fr=frame(kind,'idle',0,5);pair.paste(fr,(10+k*170,0),fr)
    pair.save(out/'resting-pair.png',optimize=True)
if __name__=='__main__':
    if '--preview' in sys.argv:previews();sys.argv.remove('--preview')
    unittest.main()
