package main

import (
	"math"
	"reflect"
	"testing"
)

func compareReducedBeat(t *testing.T, a, b Scene) {
	t.Helper()
	if math.Abs(a.left-b.left) > 1e-11 {
		t.Fatalf("left countdown drift %.17g vs %.17g", a.left, b.left)
	}
	a.left, b.left = 0, 0
	if !reflect.DeepEqual(a, b) {
		t.Fatalf("reduced scene mismatch\nexpected %#v\nobserved %#v", a, b)
	}
}

func TestReducedBeatParkingMatchesOriginalTicks(t *testing.T) {
	eligible, excluded := 0, 0
	check := func(s Scene) {
		initial := s.left
		ms := reducedBeatDelayMS(initial)
		if !s.reducedBeatParkable() || ms <= quietPollMS {
			excluded++
			return
		}
		eligible++
		a, b := s, s
		for n := uintptr(0); n < ms/100; n++ {
			a.tickTime(.1)
		}
		if !b.finishReducedBeat(float64(ms)/1000, ms, initial) || !b.run {
			t.Fatal("safe static interval rejected or crossed beat")
		}
		compareReducedBeat(t, a, b)
		// Preserve subsequent ordinary beat/pose transitions. Neither scene
		// is normalized before the next real tickTime advance.
		for j := 0; j < 30; j++ {
			a.tickTime(.1)
			b.tickTime(.1)
			compareReducedBeat(t, a, b)
		}
		// Late native dispatch is capped to the exact armed interval; early
		// external wake replays complete ordinary steps and the real residual.
		a, b = s, s
		for n := uintptr(0); n < ms/100; n++ {
			a.tickTime(.1)
		}
		if !b.finishReducedBeat(float64(ms)/1000+.75, ms, initial) {
			t.Fatal("late interval refused")
		}
		compareReducedBeat(t, a, b)
		a, b = s, s
		a.tickTime(.1)
		a.tickTime(.037)
		if !b.finishReducedBeat(.137, ms, initial) {
			t.Fatal("early external wake refused")
		}
		compareReducedBeat(t, a, b)
	}
	for pet := 0; pet < 2; pet++ {
		for id := range lib.Poses {
			s := NewScene()
			s.Reduced, s.Behavior = true, 1
			s.solo(pet, id)
			check(s)
		}
	}
	for _, score := range lib.Scores {
		for i := range score.Beats {
			s := NewScene()
			s.Reduced, s.Behavior = true, 1
			s.start(score.Beats[i:])
			check(s)
		}
	}
	if eligible < 150 || excluded == 0 || eligible+excluded != 2*len(lib.Poses)+146 {
		t.Fatalf("full reduced pose/duet roster: eligible %d excluded %d", eligible, excluded)
	}
	t.Logf("REDUCED_MODEL_PARITY eligible=%d excluded=%d completeOrdinaryTicks=true", eligible, excluded)
}

func TestReducedBeatParkingRefusesChangedOrMovingState(t *testing.T) {
	s := NewScene()
	s.Reduced, s.Behavior = true, 1
	s.solo(0, pose("wave"))
	actual := s.left
	ms := reducedBeatDelayMS(actual)
	if !s.reducedBeatParkable() || ms != 1200 {
		t.Fatal("actual ordinary 1.5 second beat not parkable")
	}
	for name, mutate := range map[string]func(*Scene){
		"enabled motion":         func(s *Scene) { s.Reduced = false },
		"released/canceled beat": func(s *Scene) { s.rest() },
		"held":                   func(s *Scene) { s.Held = 0 },
		"moving":                 func(s *Scene) { s.Pets[0].VX = 1 },
		"airborne":               func(s *Scene) { s.Pets[0].Y = 1 },
		"incorrect frame":        func(s *Scene) { s.Pets[0].Frame = 1 },
		"overlap":                func(s *Scene) { s.Pets[1].X = s.Pets[0].X + 30 },
		"changed deadline":       func(s *Scene) { s.left -= .2 },
		"unknown deadline":       func(s *Scene) { s.left = math.Inf(1) },
		"removed score":          func(s *Scene) { s.beats = nil },
		"invalid location":       func(s *Scene) { s.Pets[0].X = -1 },
	} {
		t.Run(name, func(t *testing.T) {
			v := s
			mutate(&v)
			before := v
			if v.finishReducedBeat(.2, ms, actual) || !reflect.DeepEqual(v, before) {
				t.Fatal("changed or nonstationary epoch mutated")
			}
		})
	}
	for _, spec := range []struct {
		elapsed float64
		ms      uintptr
	}{
		{math.NaN(), ms}, {math.Inf(1), ms}, {-1, ms},
		{.1, 200}, {.1, ms + 100}, {.1, ms - 1},
	} {
		v := s
		if v.finishReducedBeat(spec.elapsed, spec.ms, actual) || !reflect.DeepEqual(v, s) {
			t.Fatal("invalid timer epoch advanced")
		}
	}
	if reducedBeatDelayMS(.45) != 100 || reducedBeatDelayMS(math.NaN()) != 100 || reducedBeatDelayMS(11) != 100 {
		t.Fatal("near/invalid ordinary timer fallback")
	}
}
