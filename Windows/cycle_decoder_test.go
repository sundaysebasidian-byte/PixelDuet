package main

import (
	"bytes"
	"compress/zlib"
	"fmt"
	"io"
	"math/rand/v2"
	"sync"
	"testing"
)

func TestAllOwnedCyclePixels(t *testing.T) {
	const total = 2 * 11 * 48
	if len(lib.Poses) != 48 || len(lib.Looks) != 11 {
		t.Fatal("unexpected catalog")
	}
	const size = 4 * H * W
	var d cycleDecoder
	var old, actual [size]byte
	ids := make([]int, total)
	for i := range ids {
		ids[i] = i
	}
	rng := rand.New(rand.NewPCG(55, 71))
	for round := 0; round < 5; round++ {
		if round > 0 {
			rng.Shuffle(len(ids), func(i, j int) { ids[i], ids[j] = ids[j], ids[i] })
		}
		for _, id := range ids {
			pet, look, pose := id/(11*48), (id/48)%11, id%48
			if err := cycle(pet, look, pose, old[:]); err != nil {
				t.Fatal(err)
			}
			if err := d.cycle(pet, look, pose, actual[:]); err != nil {
				t.Fatal(err)
			}
			if old != actual || d.source.Size() != 0 {
				t.Fatalf("pixel/ownership mismatch %d/%d/%d", pet, look, pose)
			}
		}
	}
}
func oldInflate(compressed, dst []byte) error {
	r, err := zlib.NewReader(bytes.NewReader(compressed))
	if err != nil {
		return err
	}
	defer r.Close()
	_, err = io.ReadFull(r, dst)
	return err
}
func outcome(err error) string {
	if err == nil {
		return "<nil>"
	}
	return fmt.Sprintf("%T:%v", err, err)
}
func TestOwnedCycleMalformedAndRecovery(t *testing.T) {
	valid := atlas[lib.Offsets[17]:lib.Offsets[18]]
	invalidHeader := append([]byte(nil), valid...)
	invalidHeader[0] = 0
	badTail := append([]byte(nil), valid...)
	badTail[len(badTail)-1] ^= 0xff
	badBody := append([]byte(nil), valid...)
	badBody[len(badBody)/2] ^= 0xff
	rows := [][]byte{nil, {1}, valid[:2], valid[:len(valid)/2], invalidHeader, badTail, badBody, valid}
	d := cycleDecoder{}
	for _, n := range []int{0, 1, 113, 4 * H * W, 4*H*W + 1, 4*H*W + 64} {
		for _, data := range rows {
			a := bytes.Repeat([]byte{0xEE}, n)
			b := append([]byte(nil), a...)
			o := oldInflate(data, a)
			v := d.inflate(data, b)
			if outcome(o) != outcome(v) || !bytes.Equal(a, b) || d.source.Size() != 0 {
				t.Fatalf("input%d/dst%d old:%v new:%v", len(data), n, o, v)
			}
			var want, actual [4 * H * W]byte
			if err := cycle(1, 10, 47, want[:]); err != nil {
				t.Fatal(err)
			}
			if err := d.cycle(1, 10, 47, actual[:]); err != nil || want != actual {
				t.Fatalf("failed recovery: %v", err)
			}
		}
	}
}
func TestOwnedCyclesIndependentConcurrentOwners(t *testing.T) {
	var wg sync.WaitGroup
	errCh := make(chan string, 8)
	for worker := 0; worker < 8; worker++ {
		wg.Add(1)
		go func(w int) {
			defer wg.Done()
			var d cycleDecoder
			var a, b [4 * H * W]byte
			for i := w; i < 2*11*48; i += 8 {
				pet, look, id := i/(11*48), (i/48)%11, i%48
				if x, y := cycle(pet, look, id, a[:]), d.cycle(pet, look, id, b[:]); x != nil || y != nil || a != b {
					errCh <- fmt.Sprintf("%d: %v %v", i, x, y)
					return
				}
			}
		}(worker)
	}
	wg.Wait()
	close(errCh)
	for e := range errCh {
		t.Error(e)
	}
}
