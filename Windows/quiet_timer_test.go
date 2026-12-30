package main

import (
	"math"
	"math/rand/v2"
	"reflect"
	"testing"
	"time"
)

func TestQuietParkMatchesRealTickFixedPoint(t *testing.T) {
	rng := rand.New(rand.NewPCG(73, 41))
	for n := 0; n < 5000; n++ {
		s := NewScene()
		s.Behavior = n % 3
		switch n % 3 {
		case 0:
			s.Reduced = true
		case 1:
			// Quiet behavior is already explicitly selected.
		case 2:
			s.Saving = true
		}
		s.Pets[0].X = rng.Float64() * (stageW - 64 - 38)
		s.Pets[1].X = s.Pets[0].X + 38 + rng.Float64()*(stageW-64-38-s.Pets[0].X)
		if n%2 == 0 {
			s.Pets[0], s.Pets[1] = s.Pets[1], s.Pets[0]
		}
		if !s.quietParkable() {
			t.Fatalf("valid stationary scene rejected: %+v", s)
		}
		want := s
		for _, dt := range []float64{0, .001, .155, .25, 12.01} {
			s.tickTime(dt)
			if !reflect.DeepEqual(s, want) {
				t.Fatalf("parked scene changed over real tick: %+v versus %+v", s, want)
			}
		}
	}
}

func TestQuietParkRetainsEveryAwakeCause(t *testing.T) {
	cases := map[string]func(*Scene){
		"autoplay": func(s *Scene) { s.Behavior = 0 },
		"held": func(s *Scene) { s.Held = 0 },
		"active-beat": func(s *Scene) { s.solo(0, 13) },
		"floating": func(s *Scene) { s.Pets[0].Y = .05 },
		"falling": func(s *Scene) { s.Pets[0].VY = -.01 },
		"glide": func(s *Scene) { s.Pets[0].VX = .01 },
		"contact": func(s *Scene) { s.Pets[1].X = s.Pets[0].X + 37.999 },
		"offstage": func(s *Scene) { s.Pets[0].X = -1 },
		"NaN": func(s *Scene) { s.Pets[0].X = math.NaN() },
		"Inf": func(s *Scene) { s.Pets[1].X = math.Inf(1) },
		"reduced-dirty-frame": func(s *Scene) { s.Reduced = true; s.Pets[0].Frame = 1 },
	}
	for name, change := range cases {
		t.Run(name, func(t *testing.T) {
			s := NewScene()
			s.Behavior = 1
			change(&s)
			if s.quietParkable() {
				t.Fatalf("live update blocked: %+v", s)
			}
		})
	}
	s := NewScene()
	s.Behavior = 1
	s.Pets[0].X, s.Pets[1].X = 0, 38
	if !s.quietParkable() { t.Fatal("exact clear contact boundary") }
}

func TestQuietVitalsKeepsExactlyTheExistingDeadline(t *testing.T) {
	last := time.Now()
	for _, tc := range []struct {
		delta time.Duration
		cpu float64
		want uintptr
	}{
		{0, 15, 12001},
		{200 * time.Millisecond, 15, 11801},
		{11749*time.Millisecond, 15, 252},
		{11750*time.Millisecond, 15, 250},
		{12 * time.Second, 15, 250},
		{0, -1, 1001},
		{400*time.Millisecond, -1, 601},
		{750*time.Millisecond, -1, 250},
		{-time.Second, 15, 250},
	} {
		if got := quietVitalsMS(last.Add(tc.delta), last, tc.cpu); got != tc.want {
			t.Fatalf("%+v: got %d", tc, got)
		}
	}
	if quietVitalsMS(last, time.Time{}, 0) != 250 { t.Fatal("missing timestamp") }
}
