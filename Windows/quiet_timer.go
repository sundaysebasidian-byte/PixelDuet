package main

import "time"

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
