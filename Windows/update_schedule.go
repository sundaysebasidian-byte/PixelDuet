package main

import (
	"os"
	"path/filepath"
	"time"
)

const weeklyUpdateInterval = 7 * 24 * time.Hour

func weeklyUpdateDue(root string, now time.Time) bool {
	info, err := os.Stat(filepath.Join(root, "last-check"))
	return err != nil || now.Sub(info.ModTime()) >= weeklyUpdateInterval
}

// A verified feed is sufficient when there is no newer build, or when the
// copy is portable and only a notification is possible. An installed newer
// build requires successful staging before this week's check is complete.
// Incomplete/failed attempts keep the existing receipt (and hourly retry).
func recordCompletedWeeklyCheck(root string, now time.Time, resultErr error, newer, installedCopy, staged bool) error {
	if resultErr != nil || (newer && installedCopy && !staged) {
		return nil
	}
	if err := os.MkdirAll(root, 0700); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(root, "last-check"), []byte(now.UTC().Format(time.RFC3339)), 0600)
}
