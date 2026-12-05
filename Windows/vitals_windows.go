package main

import (
	"fmt"
	"time"
	"unsafe"
)

type memstat struct {
	Size, Load                                                         uint32
	Total, Available, Page, AvailPage, Virtual, AvailVirtual, Extended uint64
}
type power struct {
	AC, Flags, Percent, Saving byte
	Remaining, Full            uint32
}
type readings struct {
	CPU, Mem, Battery float64
	Used, Total       uint64
	Power             string
	Saving, OnBattery bool
}

var oldIdle, oldTotal uint64
var oldStamp time.Time

func readVitals() readings {
	v := readings{CPU: -1, Mem: -1, Battery: -1, Power: lang("Unavailable", "不可用")}
	var idle, kr, us uint64
	now := time.Now()
	if call(k, "GetSystemTimes", ptr(&idle), ptr(&kr), ptr(&us)) != 0 {
		total := kr + us
		if !oldStamp.IsZero() && now.Sub(oldStamp) <= 45*time.Second && total > oldTotal && idle >= oldIdle && idle-oldIdle <= total-oldTotal {
			v.CPU = 100 * (1 - float64(idle-oldIdle)/float64(total-oldTotal))
		}
		if total != oldTotal {
			oldTotal = total
			oldIdle = idle
			oldStamp = now
		}
	}
	var m memstat
	m.Size = uint32(unsafe.Sizeof(m))
	if call(k, "GlobalMemoryStatusEx", ptr(&m)) != 0 && m.Total > 0 && m.Available <= m.Total {
		v.Total = m.Total
		v.Used = m.Total - m.Available
		v.Mem = 100 * float64(v.Used) / float64(m.Total)
	}
	var p power
	if call(k, "GetSystemPowerStatus", ptr(&p)) != 0 {
		v.Saving = p.Saving == 1
		v.OnBattery = p.AC == 0 && p.Flags != 255 && p.Flags&128 == 0
		switch {
		case p.Flags != 255 && p.Flags&128 != 0:
			v.Power = lang("No battery", "未安装电池")
		case p.Flags == 255: // unknown
		default:
			if p.Percent <= 100 {
				v.Battery = float64(p.Percent)
			}
			switch {
			case p.AC == 0:
				v.Power = lang("On battery", "电池供电")
			case p.Flags&8 != 0:
				v.Power = lang("Charging", "充电中")
			case p.AC == 1 && p.Percent == 100:
				v.Power = lang("Full", "已充满")
			case p.AC == 1:
				v.Power = lang("Plugged in", "已接电源")
			}
		}
	}
	return v
}
func percent(v float64) string {
	if v < 0 {
		return "—"
	}
	return fmt.Sprintf("%.0f%%", v)
}
