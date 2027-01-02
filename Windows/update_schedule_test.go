package main

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestWeeklyUpdateRetriesAfterIncompleteOrFailedStage(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "last-check")
	now := time.Now()
	stale := now.Add(-8 * 24 * time.Hour).Truncate(time.Second)
	original := []byte(stale.UTC().Format(time.RFC3339))
	if err := os.WriteFile(path, original, 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(path, stale, stale); err != nil {
		t.Fatal(err)
	}
	before, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if !weeklyUpdateDue(root, now) {
		t.Fatal("expired completed receipt must be due")
	}
	phases := []struct {
		name   string
		err    error
		staged bool
	}{
		{"verified-feed-while-download-pending", nil, false},
		{"download-failed", errors.New("synthetic download failure"), true},
		{"verified-content-failed", errors.New("synthetic content verification failure"), true},
		{"stage-manifest-write-failed", errors.New("synthetic stage write failure"), true},
		{"feed-verification-failed", errors.New("synthetic feed verification failure"), false},
	}
	for _, phase := range phases {
		t.Run(phase.name, func(t *testing.T) {
			if err := recordCompletedWeeklyCheck(root, now, phase.err, true, true, phase.staged); err != nil {
				t.Fatal(err)
			}
			got, err := os.ReadFile(path)
			if err != nil || string(got) != string(original) {
				t.Fatalf("failed or incomplete result changed receipt: %q %v", got, err)
			}
			after, err := os.Stat(path)
			if err != nil {
				t.Fatal(err)
			}
			if !after.ModTime().Equal(before.ModTime()) || !weeklyUpdateDue(root, now) {
				t.Fatal("hourly retry must remain due")
			}
		})
	}
	if err := recordCompletedWeeklyCheck(root, now, nil, true, true, true); err != nil {
		t.Fatal(err)
	}
	complete, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(path)
	if err != nil || string(got) != now.UTC().Format(time.RFC3339) {
		t.Fatalf("successful stage did not write exact receipt: %q %v", got, err)
	}
	if weeklyUpdateDue(root, complete.ModTime()) || weeklyUpdateDue(root, complete.ModTime().Add(weeklyUpdateInterval-time.Second)) {
		t.Fatal("successful staging must suppress repeated weekly prompts, including a declined confirmation")
	}
	if !weeklyUpdateDue(root, complete.ModTime().Add(weeklyUpdateInterval)) {
		t.Fatal("exact weekly boundary must be due")
	}
}

// The original implementation wrote this exact receipt as soon as feed
// verification succeeded. Demonstrate the causal difference on real files,
// using the same unchanged seven-day due predicate; no live network required.
func TestWeeklyUpdateOriginalFeedOnlyReceiptSuppressesRetry(t *testing.T) {
	originalRoot := t.TempDir()
	fixedRoot := t.TempDir()
	now := time.Now()
	if err := os.WriteFile(filepath.Join(originalRoot, "last-check"), []byte(now.UTC().Format(time.RFC3339)), 0600); err != nil {
		t.Fatal(err)
	}
	originalReceipt, err := os.Stat(filepath.Join(originalRoot, "last-check"))
	if err != nil {
		t.Fatal(err)
	}
	hourly := originalReceipt.ModTime().Add(time.Hour)
	if weeklyUpdateDue(originalRoot, hourly) {
		t.Fatal("original feed-only behavior not reproduced")
	}
	if err := recordCompletedWeeklyCheck(fixedRoot, now, nil, true, true, false); err != nil {
		t.Fatal(err)
	}
	if err := recordCompletedWeeklyCheck(fixedRoot, now, errors.New("synthetic download failure"), true, true, true); err != nil {
		t.Fatal(err)
	}
	if !weeklyUpdateDue(fixedRoot, hourly) {
		t.Fatal("fixed failed staging must be eligible on the hourly wake")
	}
}

func TestWeeklyUpdateCompletedNoNewerOrPortable(t *testing.T) {
	for _, row := range []struct {
		name           string
		newer, install bool
	}{
		{"no-newer-installed", false, true},
		{"no-newer-portable", false, false},
		{"newer-portable-notification", true, false},
	} {
		t.Run(row.name, func(t *testing.T) {
			root := t.TempDir()
			if !weeklyUpdateDue(root, time.Now()) {
				t.Fatal("missing receipt must be due")
			}
			if err := recordCompletedWeeklyCheck(root, time.Now(), nil, row.newer, row.install, false); err != nil {
				t.Fatal(err)
			}
			info, err := os.Stat(filepath.Join(root, "last-check"))
			if err != nil {
				t.Fatal(err)
			}
			if weeklyUpdateDue(root, info.ModTime()) {
				t.Fatal("resolved check must retain ordinary weekly cadence")
			}
		})
	}
}

func TestWeeklyUpdateMissingReceiptAndWriteFailure(t *testing.T) {
	root := filepath.Join(t.TempDir(), "not-yet-created")
	now := time.Now()
	if err := recordCompletedWeeklyCheck(root, now, nil, true, true, false); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(root); !os.IsNotExist(err) {
		t.Fatal("incomplete newer installed check must not create receipt directory")
	}
	if err := recordCompletedWeeklyCheck(root, now, errors.New("synthetic failure"), true, true, true); err != nil {
		t.Fatal(err)
	}
	if !weeklyUpdateDue(root, now) {
		t.Fatal("failed new check must stay due")
	}
	if err := os.WriteFile(root, []byte("not a directory"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := recordCompletedWeeklyCheck(root, now, nil, true, true, true); err == nil {
		t.Fatal("cannot record a completed check at invalid receipt location")
	}
	if !weeklyUpdateDue(root, now) {
		t.Fatal("unwritable receipt must not suppress retry")
	}
}
