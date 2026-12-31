package main

import (
	"math"
	"time"
)

// Use the existing vitals deadline and strict > comparison. The regular
// 250ms timer remains the fallback when the deadline is close or unknown.
const quietPollMS = 250
const pinnedPollMS = 160

// A pinned card does not need transient hover reconciliation. Keep the
// existing two-second card sample, one-second unknown-CPU retry, and exact
// ordinary 160ms fallback near a due deadline.
func pinnedVitalsMS(now, last time.Time, cpu float64) uintptr {
	elapsed := now.Sub(last)
	if last.IsZero() || elapsed < 0 {
		return pinnedPollMS
	}
	period := 2 * time.Second
	if cpu < 0 {
		period = time.Second
	}
	remaining := period - elapsed
	if remaining <= pinnedPollMS*time.Millisecond {
		return pinnedPollMS
	}
	return uintptr(remaining/time.Millisecond + 1)
}

func pinnedRestAllowed(suspended, hidden, pinned, cardUp bool, down int, drag, menuOpen bool) bool {
	return !suspended && !hidden && pinned && cardUp && down < 0 && !drag && !menuOpen
}

func quietVitalsMS(now, last time.Time, cpu float64) uintptr {
	elapsed := now.Sub(last)
	if last.IsZero() || elapsed < 0 {
		return quietPollMS
	}
	period := 12 * time.Second
	if cpu < 0 {
		period = time.Second
	}
	remaining := period - elapsed
	if remaining <= quietPollMS*time.Millisecond {
		return quietPollMS
	}
	return uintptr(remaining/time.Millisecond + 1)
}

// Wake at least one original 250 ms model tick before autoplay can start.
// Unknown, near, and invalid state use the ordinary timer.
func autoplayRestMS(cooldown float64) uintptr {
	if math.IsNaN(cooldown) || cooldown <= .5 || cooldown > 10 {
		return quietPollMS
	}
	return max(quietPollMS, uintptr(math.Floor((cooldown-.25)*1000)))
}

// While asleep the only evolving field was cooldown. Cover at most the
// previously armed interval and leave the final ordinary model tick intact,
// even if Windows delivers a late callback. No physics or beat fast-forward.
func (s *Scene) finishAutoplayRest(elapsed float64, armedMS uintptr, armedCooldown float64) bool {
	if armedMS <= quietPollMS || armedMS > autoplayRestMS(armedCooldown) ||
		!s.autoplayRestParkable() || s.cooldown != armedCooldown ||
		math.IsNaN(elapsed) || math.IsInf(elapsed, 0) || elapsed < 0 {
		return false
	}
	s.cooldown -= math.Min(elapsed, float64(armedMS)/1000)
	return true
}

// Quantize the sleep interval to original 100 ms reduced-motion timer
// intervals and leave the final ordinary tick(s) before the next pose.
func reducedBeatDelayMS(left float64) uintptr {
	if math.IsNaN(left) || left <= .5 || left > 10 {
		return 100
	}
	return max(100, uintptr(math.Floor((left-.25)*10))*100)
}

// A reduced beat still uses the original simulation. Coalesce only a
// previously admitted stationary interval, bounded by the original armed
// deadline, and never advance through a beat boundary. Reuse ordinary
// 100 ms tickTime slices rather than duplicating the countdown math.
func (s *Scene) finishReducedBeat(elapsed float64, armedMS uintptr, armedLeft float64) bool {
	if armedMS <= quietPollMS || armedMS%100 != 0 || armedMS > reducedBeatDelayMS(armedLeft) ||
		!s.reducedBeatParkable() || s.left != armedLeft ||
		math.IsNaN(elapsed) || math.IsInf(elapsed, 0) || elapsed < 0 {
		return false
	}
	armedSeconds := float64(armedMS) / 1000
	if elapsed >= armedSeconds {
		// The armed deadline is an exact multiple of the ordinary timer.
		// Replay exactly that count, avoiding floating point residual ticks.
		for n := uintptr(0); n < armedMS/100; n++ {
			s.tickTime(.1)
		}
		return true
	}
	full := int(math.Floor(elapsed * 10))
	for n := 0; n < full; n++ {
		s.tickTime(.1)
	}
	if residual := elapsed - float64(full)/10; residual > 0 {
		s.tickTime(residual)
	}
	return true
}
