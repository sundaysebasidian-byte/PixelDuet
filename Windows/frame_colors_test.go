package main

import "testing"

// Every original palette index and cycle remains byte-identical, including
// transparent pixels, both pets, costumes, and all four animation frames.
func TestFrameColorsEverySpriteAndInvalidation(t *testing.T) {
	var owner [2]frameColors
	var raw [4 * H * W]byte
	for pet := 0; pet < 2; pet++ {
		for look := range lib.Looks {
			for pose := range lib.Poses {
				if err := cycle(pet, look, pose, raw[:]); err != nil {
					t.Fatal(err)
				}
				c := &owner[pet]
				other := owner[1-pet]
				c.invalidate()
				if c.valid != 0 {
					t.Fatal("invalidate")
				}
				// Exercise non-sequential, repeated frames so both frame key
				// and generation invalidation are necessary.
				for _, frame := range []int{3, 0, 1, 3, 2, 0, 2, 1} {
					got := c.pixels(raw[:], frame)
					for i, v := range raw[frame*H*W:(frame+1)*H*W] {
						want := uint32(0xff00ff)
						if v != 0 {
							want = lib.Palette[v]
						}
						if got[i] != want {
							t.Fatalf("pet=%d look=%d pose=%d frame=%d pixel=%d", pet, look, pose, frame, i)
						}
					}
					if c.pixels(raw[:], frame) != got {
						t.Fatal("same frame not retained")
					}
				}
				if c.valid != 15 || owner[1-pet] != other {
					t.Fatal("frame key or cross-pet cache ownership")
				}
			}
		}
	}
}

func TestFrameColorsBoundedNoAllocationWarmOrCold(t *testing.T) {
	var c frameColors
	var raw [4 * H * W]byte
	if e := cycle(0, 0, 0, raw[:]); e != nil {
		t.Fatal(e)
	}
	got := testing.AllocsPerRun(1000, func() {
		c.invalidate()
		for i := 0; i < 4; i++ {
			if c.pixels(raw[:], i) == nil {
				panic("missing frame")
			}
		}
	})
	if got != 0 {
		t.Fatalf("cold cache allocated %g", got)
	}
	if got = testing.AllocsPerRun(1000, func() { c.pixels(raw[:], 0) }); got != 0 {
		t.Fatalf("warm cache allocated %g", got)
	}
}
