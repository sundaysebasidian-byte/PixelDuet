package main

import (
	"bytes"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"math"
	mrand "math/rand/v2"
	"net/url"
	"strings"
	"testing"
)

func TestCompleteCatalog(t *testing.T) {
	if len(lib.Poses) != 48 || len(lib.Scores) != 42 || len(lib.Looks) != 11 {
		t.Fatal("catalog changed; inspect parity")
	}
	names := map[string]bool{}
	for _, s := range lib.Scores {
		if s.Name == "" || names[s.Name] || len(s.Beats) < 2 {
			t.Fatal(s.Name)
		}
		names[s.Name] = true
		for _, b := range s.Beats {
			if b.Seconds <= 0 {
				t.Fatal(s.Name)
			}
			for _, c := range b.Pets {
				if c.Pose < 0 || c.Pose >= 48 || c.X < 0 || c.X > 1 || c.Hop < 0 {
					t.Fatal(c)
				}
			}
		}
	}
	var f [4 * H * W]byte
	for pet := 0; pet < 2; pet++ {
		for outfit := 0; outfit < 11; outfit++ {
			for p := 0; p < 48; p++ {
				if err := cycle(pet, outfit, p, f[:]); err != nil {
					t.Fatal(err)
				}
				for n := 0; n < 4; n++ {
					var visible int
					for _, b := range f[n*H*W : (n+1)*H*W] {
						if int(b) >= len(lib.Palette) {
							t.Fatal("palette", b)
						}
						if b != 0 {
							visible++
						}
					}
					if visible < 30 || visible > 850 {
						t.Fatal("bad frame", pet, outfit, p, n)
					}
				}
			}
		}
	}
}
func TestAllMovementsReachable(t *testing.T) {
	for _, n := range []int{48, 42} {
		seen := map[int]bool{}
		s := NewScene()
		for i := 0; i < n; i++ {
			k := s.SoloNext[0]
			if n == 48 {
				s.nextSolo(0)
			} else {
				k = s.DuoNext
				s.nextDuo()
			}
			if seen[k] {
				t.Fatal("repeated move before cycle ends", n, k)
			}
			seen[k] = true
		}
	}
}
func TestLongRunBoundedInteractive(t *testing.T) {
	s := NewScene()
	rng := mrand.New(mrand.NewPCG(232, 17))
	for i := range 125000 {
		if i%255 == 0 {
			s.solo(i%2, i%48)
		}
		if i%391 == 0 {
			s.nextDuo()
		}
		if i%777 == 0 {
			s.Reduced = !s.Reduced
		}
		if i%371 == 0 {
			s.Held = 0
		} else if i%371 == 12 {
			s.Held = -1
		}
		if i%419 == 0 {
			s.Pets[1].VY = 250
		}
		s.tickTime(rng.Float64() * .13)
		for _, p := range s.Pets {
			if math.IsNaN(p.X+p.Y) || p.X < 0 || p.X > stageW-64 || p.Y < 0 || p.Y > stageH-56 || p.Frame < 0 || p.Frame > 3 {
				t.Fatal(i, p)
			}
		}
	}
	s.Held = -1
	s.Reduced = false
	s.nextDuo()
	s.tickTime(.2)
	if !s.run {
		t.Fatal("lost input after soak")
	}
}
func TestReducedMotionAndQuiet(t *testing.T) {
	s := NewScene()
	s.Reduced = true
	s.Behavior = 1
	x := s.Pets[0].X
	s.solo(0, pose("jump"))
	for range 900 {
		s.tickTime(.1)
		if s.Pets[0].X != x || s.Pets[0].Y != 0 || s.Pets[0].Frame != 0 {
			t.Fatal(s.Pets[0])
		}
	}
	if s.run {
		t.Fatal("never settled")
	}
}
func TestVitalHysteresis(t *testing.T) {
	l := Latch{}
	for _, c := range []struct {
		a, b, c float64
		want    int
	}{{90, 50, -1, 1}, {70, 50, -1, 1}, {62, 50, -1, 0}, {-1, 90, -1, 2}, {-1, 78, 14, 3}, {-1, 78, 20, 3}, {1, 78, 22, 2}, {1, 77, -1, 0}, {-1, 101, 255, 0}} {
		if v := l.sample(c.a, c.b, c.c); v != c.want {
			t.Fatal(c, v)
		}
	}
}
func TestUpdatePinAndTamper(t *testing.T) {
	pem, _ := base64.StdEncoding.DecodeString(updatePublicKey)
	p, e := x509.ParsePKIXPublicKey(pem)
	if e != nil {
		t.Fatal(e)
	}
	if p.(*rsa.PublicKey).N.BitLen() != 3072 {
		t.Fatal("expected production key")
	}
	k, e := rsa.GenerateKey(rand.Reader, 3072)
	if e != nil {
		t.Fatal(e)
	}
	der, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	pub := base64.StdEncoding.EncodeToString(der)
	body := []byte("fixture exe")
	h := sha256.Sum256(body)
	m := manifest{1, 2, "0.1.1", "windows-amd64", hex.EncodeToString(h[:]), int64(len(body))}
	signed := func(m manifest) []byte {
		b, _ := json.Marshal(m)
		hash := sha256.Sum256(b)
		sig, _ := rsa.SignPKCS1v15(rand.Reader, k, crypto.SHA256, hash[:])
		v, _ := json.Marshal(envelope{base64.StdEncoding.EncodeToString(b), base64.StdEncoding.EncodeToString(sig)})
		return v
	}
	wrapped := signed(m)
	if n, e := unpack(wrapped, pub); e != nil || n != m {
		t.Fatal(n, e)
	}
	if _, e := unpack(wrapped, updatePublicKey); e == nil {
		t.Fatal("wrong signer accepted")
	}
	var env envelope
	json.Unmarshal(wrapped, &env)
	env.Payload = base64.StdEncoding.EncodeToString([]byte("{}"))
	bad, _ := json.Marshal(env)
	if _, e := unpack(bad, pub); e == nil {
		t.Fatal("modified data accepted")
	}
	for _, modify := range []func(*manifest){func(x *manifest) { x.Platform = "darwin" }, func(x *manifest) { x.Version = "../bad" }, func(x *manifest) { x.Build = 0 }, func(x *manifest) { x.Size = 100 << 20 }, func(x *manifest) { x.SHA256 = "?" }} {
		a := m
		modify(&a)
		if _, e := unpack(signed(a), pub); e == nil {
			t.Fatal(a)
		}
	}
	var dst bytes.Buffer
	if e := verifyContent(bytes.NewReader(body), m, &dst); e != nil || !bytes.Equal(body, dst.Bytes()) {
		t.Fatal(e)
	}
	for _, s := range []string{"", string(body) + "!", "Fixture exe"} {
		if e := verifyContent(strings.NewReader(s), m, &dst); e == nil {
			t.Fatal("changed artifact accepted")
		}
	}
	for _, s := range []string{"https://github.com.evil.invalid/x", "http://github.com/x", "https://person@github.com/a", "https://github.com:999/x"} {
		u, _ := url.Parse(s)
		if trustedURL(u) {
			t.Fatal(s)
		}
	}
}
func TestPowerSaverSuppressesOnlyAutoplay(t *testing.T) {
	s := NewScene()
	s.Behavior = 2
	s.Saving = true
	for range 300 {
		s.tickTime(.15)
	}
	if s.run || s.tick != 0 {
		t.Fatal("ambient motion on power saver")
	}
	s.nextDuo()
	s.tickTime(.05)
	if !s.run {
		t.Fatal("power saver disabled direct controls")
	}
	s.rest()
	s.Saving = false
	for range 100 {
		s.tickTime(.15)
	}
	if s.tick == 0 {
		t.Fatal("autoplay did not resume")
	}
}
