package main

// The two live sprites have at most four frames each. A decoded cycle can
// be painted repeatedly as the same frame moves between window positions.
// Cache only the current cycle on each UI-thread-owned sprite; old cycles
// and palettes are never retained. A pose/outfit change clears the mask.
type frameColors struct {
	valid  uint8
	frames [4][H * W]uint32
}

func (c *frameColors) invalidate() { c.valid = 0 }

func (c *frameColors) pixels(cycle []byte, frame int) *[H * W]uint32 {
	bit := uint8(1) << uint(frame)
	dst := &c.frames[frame]
	if c.valid&bit == 0 {
		i := frame * H * W
		for j, v := range cycle[i:i+H*W] {
			if v == 0 {
				dst[j] = 0xff00ff
			} else {
				dst[j] = lib.Palette[v]
			}
		}
		c.valid |= bit
	}
	return dst
}
