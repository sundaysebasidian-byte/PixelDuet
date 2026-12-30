package main

import (
	"math"
	"math/rand/v2"
	"reflect"
	"testing"
)

// Use the unmodified tickTime as the oracle (in small <=250ms increments).
// The coalesced path changes exactly the cooldown and leaves the final
// ordinary model tick to begin the very same deterministic beat.
func TestAutoplayRestMatchesOrdinaryTickSequence(t *testing.T) {
	rng := rand.New(rand.NewPCG(314, 29))
	for n:=0; n<6000; n++ {
		s:=NewScene()
		s.Behavior = (n%2)*2
		s.tick = n % 72
		s.rest()
		s.Pets[0].X = rng.Float64() * (stageW-64-38)
		s.Pets[1].X = s.Pets[0].X + 38 + rng.Float64()*(stageW-64-38-s.Pets[0].X)
		if n%3==0 {s.Pets[0],s.Pets[1]=s.Pets[1],s.Pets[0]}
		s.cooldown = .51 + rng.Float64()*9.49
		armed:=autoplayRestMS(s.cooldown)
		if armed<=quietPollMS || !s.autoplayRestParkable(){t.Fatalf("eligible scene rejected: %+v",s)}
		a,b:=s,s
		seconds:=float64(armed)/1000
		if n%4==0 {seconds*=rng.Float64()}
		for left:=seconds;left>0; {
			d:=math.Min(left,.25)
			a.tickTime(d)
			left-=d
		}
		if !b.finishAutoplayRest(seconds,armed,s.cooldown) {t.Fatal("bound parked elapsed rejected")}
		if math.Abs(a.cooldown-b.cooldown)>1e-12 || a.run || b.run {t.Fatalf("cooldown mismatch: %g %g",a.cooldown,b.cooldown)}
		// Floating subtraction association is not physical state; compare
		// the full model on the same remaining cooldown before next action.
		b.cooldown=a.cooldown
		if !reflect.DeepEqual(a,b) {t.Fatalf("physical state changed: %+v versus %+v",a,b)}
		for x:=0;x<50 && !a.run;x++ { a.tickTime(.25); b.tickTime(.25) }
		if !a.run || !reflect.DeepEqual(a,b) {t.Fatal("original final action differed")}
	}
}
func TestAutoplayRestLateAndEarlyWake(t *testing.T) {
	for _,c:=range []float64{.501,1,4,7,10} {
		s:=NewScene(); s.cooldown=c
		armed:=autoplayRestMS(c)
		if armed>quietPollMS {
			late:=s
			if !late.finishAutoplayRest(50,armed,c) || late.cooldown<.25-1e-12 || late.run || late.tick!=s.tick {t.Fatal("late time crossed ordinary action boundary")}
			e:=s
			if !e.finishAutoplayRest(.001,armed,c) || math.Abs(e.cooldown-(c-.001))>1e-12 {t.Fatal("early event lost actual elapsed")}
		}
	}
	for _,c:=range []float64{-.1,0,.25,.5,10.01,math.NaN(),math.Inf(1),math.Inf(-1)} {
		if autoplayRestMS(c)!=quietPollMS {t.Fatalf("invalid/deadline %v",c)}
	}
}
func TestAutoplayRestRefusesMutatedOrMovingScene(t *testing.T) {
	cases:=map[string]func(*Scene){
		"quiet":func(s *Scene){s.Behavior=1},
		"reduced":func(s *Scene){s.Reduced=true},
		"saving":func(s *Scene){s.Saving=true},
		"hold":func(s *Scene){s.Held=0},
		"beat":func(s *Scene){s.nextSolo(0)},
		"cooled-update":func(s *Scene){s.cooldown=6},
		"contact":func(s *Scene){s.Pets[1].X=s.Pets[0].X+37.99},
		"glide":func(s *Scene){s.Pets[0].VX=.01},
		"fall":func(s *Scene){s.Pets[0].VY=-.01},
		"float":func(s *Scene){s.Pets[0].Y=.01},
		"offstage":func(s *Scene){s.Pets[0].X=-1},
		"Infinite":func(s *Scene){s.Pets[0].X=math.Inf(1)},
	}
	for name,change:=range cases { t.Run(name,func(t *testing.T){
		s:=NewScene(); change(&s); old:=s
		if s.finishAutoplayRest(2,6750,7) || !reflect.DeepEqual(s,old){t.Fatalf("mutated %s consumed old debt",name)}
	})}
	s:=NewScene();old:=s
	for _,tc:=range []struct{elapsed float64; rate uintptr; cooldown float64}{
		{-1,6750,7},{math.NaN(),6750,7},{math.Inf(1),6750,7},{0,6751,7},{0,250,7},{0,6750,math.NaN()},
	}{
		if s.finishAutoplayRest(tc.elapsed,tc.rate,tc.cooldown)||!reflect.DeepEqual(s,old){t.Fatal("invalid armed interval consumed")}
	}
}
