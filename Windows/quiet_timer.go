package main

import (
	"math"
	"time"
)

// Use the existing vitals deadline and strict > comparison. The regular
// 250ms timer remains the fallback when the deadline is close or unknown.
const quietPollMS = 250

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
	return max(quietPollMS, uintptr(math.Floor((cooldown - .25) * 1000)))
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
