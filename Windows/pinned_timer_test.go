package main

import (
	"testing"
	"time"
)

func TestPinnedVitalsDeadline(t *testing.T) {
	now := time.Unix(500, 0)
	for _, tc := range []struct {
		age  time.Duration
		cpu  float64
		want uintptr
	}{
		{0, 20, 2001},
		{time.Second, 20, 1001},
		{1839 * time.Millisecond, 20, 162},
		{1840 * time.Millisecond, 20, pinnedPollMS},
		{2 * time.Second, 20, pinnedPollMS},
		{3 * time.Second, 20, pinnedPollMS},
		{-time.Second, 20, pinnedPollMS},
		{0, -1, 1001},
		{500 * time.Millisecond, -1, 501},
		{840 * time.Millisecond, -1, pinnedPollMS},
	} {
		if got := pinnedVitalsMS(now, now.Add(-tc.age), tc.cpu); got != tc.want {
			t.Fatalf("age=%s cpu=%g got %d want %d", tc.age, tc.cpu, got, tc.want)
		}
	}
	if pinnedVitalsMS(now, time.Time{}, 0) != pinnedPollMS {
		t.Fatal("unknown last sample")
	}
}

func TestPinnedRestOnlyStableOwnedCard(t *testing.T) {
	accepted := 0
	for mask := 0; mask < 64; mask++ {
		suspended, hidden, pinned, card, drag, menu := mask&1 != 0, mask&2 != 0, mask&4 != 0, mask&8 != 0, mask&16 != 0, mask&32 != 0
		for _, down := range []int{-1, 0, 1} {
			want := mask == 12 && down < 0
			got := pinnedRestAllowed(suspended, hidden, pinned, card, down, drag, menu)
			if got != want {
				t.Fatalf("mask %d down %d expected %v got %v", mask, down, want, got)
			}
			if got {
				accepted++
			}
		}
	}
	if accepted != 1 {
		t.Fatal("unexpected additional resting card states")
	}
}

func TestPinnedRestPreservesOriginalAutoplayBound(t *testing.T) {
	now := time.Unix(500, 0)
	for _, age := range []time.Duration{0, 500 * time.Millisecond, 1300 * time.Millisecond, 1900 * time.Millisecond} {
		for _, cooldown := range []float64{.51, .75, 1, 2, 5, 9} {
			s := NewScene()
			s.cooldown = cooldown
			armed := min(pinnedVitalsMS(now, now.Add(-age), 20), autoplayRestMS(cooldown))
			if armed > quietPollMS {
				if !s.finishAutoplayRest(float64(armed)/1000, armed, cooldown) || s.run || s.cooldown < .25-1e-12 {
					t.Fatal("pinned card autoplay wake crossed original deadline")
				}
			}
		}
	}
}
