// Pixel Duet Windows: deterministic scene, independent of Win32 or wall-clock timers.
package main

import (
	"bytes"
	"compress/zlib"
	_ "embed"
	"encoding/json"
	"io"
	"math"
)

//go:embed art/catalog.json
var catalogJSON []byte

//go:embed art/atlas.bin
var atlas []byte

type Cue struct {
	Pose   int
	X, Hop float64
}
type Beat struct {
	Seconds float64
	Pets    [2]Cue
}
type Score struct {
	Name  string
	Beats []Beat
}
type Catalog struct {
	Poses, Looks []string
	Palette      []uint32
	Labels       [][2][2]string
	Offsets      []int
	Scores       []Score
}

var lib Catalog

func init() {
	if err := json.Unmarshal(catalogJSON, &lib); err != nil {
		panic(err)
	}
}
func clip(v, lo, hi float64) float64 { return math.Max(lo, math.Min(v, math.Max(lo, hi))) }
func pose(id string) int {
	for i, p := range lib.Poses {
		if p == id {
			return i
		}
	}
	return 0
}

const W = 32
const H = 28
const stageW = 276.
const stageH = 138.

func cycle(pet, look, id int, dst []byte) error {
	i := (pet*len(lib.Looks)+look)*len(lib.Poses) + id
	r, e := zlib.NewReader(bytes.NewReader(atlas[lib.Offsets[i]:lib.Offsets[i+1]]))
	if e != nil {
		return e
	}
	defer r.Close()
	_, e = io.ReadFull(r, dst)
	return e
}

// One decoder belongs to the UI thread's current sprite-cycle loader. Resetting
// reuses the inflater's working storage; the generated atlas and pixel bytes
// are untouched. Other owners use their own decoder or the original cycle.
type cycleDecoder struct {
	source bytes.Reader
	reader io.ReadCloser
}

func (d *cycleDecoder) cycle(pet, look, id int, dst []byte) error {
	i := (pet*len(lib.Looks)+look)*len(lib.Poses) + id
	return d.inflate(atlas[lib.Offsets[i]:lib.Offsets[i+1]], dst)
}

func (d *cycleDecoder) inflate(compressed, dst []byte) error {
	d.source.Reset(compressed)
	defer d.source.Reset(nil)
	if d.reader == nil {
		r, err := zlib.NewReader(&d.source)
		if err != nil {
			return err
		}
		d.reader = r
	} else if err := d.reader.(zlib.Resetter).Reset(&d.source, nil); err != nil {
		// An invalid header is not a live decoder, and the next call starts fresh.
		d.reader = nil
		return err
	}
	_, err := io.ReadFull(d.reader, dst)
	_ = d.reader.Close() // Same return-value contract as the original cycle.
	if err != nil {
		d.reader = nil
	}
	return err
}

type Pet struct {
	X, Y, VX, VY, Goal float64
	Pose, Frame        int
	Age                float64
}
type Scene struct {
	Pets                [2]Pet
	beats               []Beat
	left, cooldown      float64
	SoloNext            [2]int
	DuoNext, tick       int
	Held                int
	Reduced, Saving     bool
	Behavior, Condition int
	run                 bool
}

func NewScene() Scene {
	s := Scene{Held: -1, SoloNext: [2]int{13, 13}, cooldown: 7}
	s.Pets[0].X = 65
	s.Pets[1].X = 185
	return s
}
func (s *Scene) rest() {
	s.beats = nil
	s.run = false
	rest := [4][2]string{{"idle", "idle"}, {"hot", "wave"}, {"focus", "sit"}, {"lowPower", "sleep"}}[s.Condition]
	for i := range s.Pets {
		p := &s.Pets[i]
		p.Pose = pose(rest[i])
		p.Frame = 0
		p.Goal = p.X
		p.Age = 0
	}
	s.cooldown = float64(7 + s.tick%4)
	if s.Behavior == 2 {
		s.cooldown = float64(4 + s.tick%3)
	}
}
func (s *Scene) start(b []Beat) {
	if len(b) == 0 {
		return
	}
	s.beats = b
	s.run = true
	s.enter()
}
func (s *Scene) enter() {
	b := s.beats[0]
	s.left = b.Seconds
	for i, c := range b.Pets {
		p := &s.Pets[i]
		p.Pose = c.Pose
		p.Age = 0
		p.Frame = 0
		p.Goal = clip(c.X*(stageW-64), 0, stageW-64)
		if !s.Reduced && p.Y <= 1 {
			p.VY = c.Hop
		}
	}
}
func (s *Scene) solo(i, id int) {
	b := Beat{Seconds: 1.5}
	for j, p := range s.Pets {
		b.Pets[j] = Cue{Pose: 0, X: p.X / (stageW - 64)}
	}
	c := &b.Pets[i]
	c.Pose = id
	d := map[string]float64{"walk": .26, "run": .40, "pounce": .26, "prance": .26, "shuffle": .17, "tiptoe": .17}[lib.Poses[id]]
	if c.X > .5 {
		d = -d
	}
	c.X = clip(c.X+d, 0, 1)
	switch lib.Poses[id] {
	case "pounce", "jump":
		c.Hop = 230
	case "prance", "celebrate":
		c.Hop = 155
	case "blink":
		b.Seconds = .45
	}
	s.start([]Beat{b})
}
func (s *Scene) nextSolo(i int) {
	s.solo(i, s.SoloNext[i])
	s.SoloNext[i] = (s.SoloNext[i] + 13) % len(lib.Poses)
}
func (s *Scene) nextDuo() {
	s.start(lib.Scores[s.DuoNext].Beats)
	s.DuoNext = (s.DuoNext + 11) % len(lib.Scores)
}

// stationaryRest identifies a fixed physical/frame state of tickTime.
// Autoplay can still change the cooldown, so callers must handle its deadline.
func (s *Scene) stationaryRest() bool { return !s.run && s.stationarySprites() }

// Shared fixed geometry predicate, also used by a reduced-motion beat where
// the scene remains running but only its countdown is allowed to advance.
func (s *Scene) stationarySprites() bool {
	if s.Held != -1 {
		return false
	}
	for _, p := range s.Pets {
		if math.IsNaN(p.X) || p.X < 0 || p.X > stageW-64 ||
			p.Y != 0 || p.VX != 0 || p.VY != 0 || (s.Reduced && p.Frame != 0) {
			return false
		}
	}
	return math.Abs(s.Pets[0].X-s.Pets[1].X) >= 38
}

// Only an already stationary, running reduced-motion beat is eligible.
func (s *Scene) reducedBeatParkable() bool {
	return s.Reduced && s.run && len(s.beats) != 0 &&
		s.left > .5 && s.left <= 10 && s.stationarySprites()
}

// quietParkable retains the existing exact no-autoplay fixed point.
func (s *Scene) quietParkable() bool {
	return (s.Behavior == 1 || s.Reduced || s.Saving) && s.stationaryRest()
}

// A normal resting autoplay scene has exactly one progressing field. The
// original model owns the final ordinary tick and all animation/physics.
func (s *Scene) autoplayRestParkable() bool {
	return (s.Behavior == 0 || s.Behavior == 2) && !s.Reduced && !s.Saving &&
		s.cooldown > .25 && s.cooldown <= 10 && s.stationaryRest()
}

func (s *Scene) tickTime(dt float64) {
	dt = clip(dt, 0, .25)
	if s.Held < 0 && !s.run && s.Behavior != 1 && !s.Reduced && !s.Saving {
		s.cooldown -= dt
		if s.cooldown <= 0 {
			s.tick++
			if s.tick%4 == 0 || (s.Behavior == 2 && s.tick%3 == 0) {
				s.nextDuo()
			} else {
				s.solo(s.tick%2, pose([]string{"blink", "nod", "shake", "listen", "blush", "pounce"}[s.tick%6]))
			}
		}
	}
	for left := dt; left > 0; {
		d := math.Min(left, 1./60)
		left -= d
		if s.run {
			s.left -= d
			if s.left <= 0 {
				s.beats = s.beats[1:]
				if len(s.beats) == 0 {
					s.rest()
				} else {
					s.enter()
				}
			}
		}
		for i := range s.Pets {
			if i == s.Held {
				continue
			}
			p := &s.Pets[i]
			if s.Reduced {
				p.Frame = 0
				p.VX = 0
				p.VY = 0
				p.Y = 0
				continue
			}
			if s.run {
				p.VX += (clip((p.Goal-p.X)*7, -160, 160) - p.VX) * (-math.Expm1(-14 * d))
				p.Age += d
				p.Frame = int(p.Age*9) % 4
			} else if p.Y <= .01 {
				p.VX = math.Copysign(math.Max(0, math.Abs(p.VX)-602.25*d), p.VX)
			}
			if p.Y > 0 || p.VY > 0 {
				factor := 1 / (1 + .00165*math.Hypot(p.VX, p.VY)*d)
				p.VX *= factor
				p.VY = p.VY*factor - 1095*d
			}
			p.X += p.VX * d
			p.Y += p.VY * d
			if p.X < 0 || p.X > stageW-64 {
				p.X = clip(p.X, 0, stageW-64)
				p.VX *= -.35
			}
			if p.Y < 0 {
				p.Y = 0
				p.VY = -p.VY * clip(.42*(math.Abs(p.VY)-140)/260, 0, .42)
			}
			if p.Y > stageH-56 {
				p.Y = stageH - 56
				p.VY = math.Min(0, -.30*p.VY)
			}
		}
		a, b := &s.Pets[0], &s.Pets[1]
		dx := b.X - a.X
		dy := b.Y - a.Y
		if math.Abs(dy) < 42 && math.Abs(dx) < 38 {
			if math.Abs(dy) > math.Abs(dx) && math.Abs(dy) > 15 {
				top, base := a, b
				ti := 0
				if dy > 0 {
					top, base = b, a
					ti = 1
				}
				if s.Held != ti {
					top.Y = math.Min(stageH-56, base.Y+42)
					top.VY = math.Max(0, top.VY)
				}
			} else {
				sgn := 1.
				if dx < 0 {
					sgn = -1
				}
				gap := (38 - math.Abs(dx))
				if s.Held == 0 {
					b.X = clip(b.X+sgn*gap, 0, stageW-64)
				} else if s.Held == 1 {
					a.X = clip(a.X-sgn*gap, 0, stageW-64)
				} else {
					m := clip((a.X+b.X)/2, 19, stageW-64-19)
					a.X = m - sgn*19
					b.X = m + sgn*19
				}
			}
		}
	}
}

type Latch struct{ busy, crowd, low bool }

func (l *Latch) sample(cpu, mem, battery float64) int {
	f := func(v float64, old bool, on, off float64) bool {
		return v >= 0 && v <= 100 && (v >= on || (old && v > off))
	}
	l.busy = f(cpu, l.busy, 80, 62)
	l.crowd = f(mem, l.crowd, 88, 77)
	l.low = battery >= 0 && battery <= 100 && (battery <= 15 || l.low && battery < 22)
	if l.low {
		return 3
	}
	if l.crowd {
		return 2
	}
	if l.busy {
		return 1
	}
	return 0
}
