package machine

import "core:sync"
import "core:time"

Pressure :: enum {
	Unknown,
	Plenty,
	Low,
	Critical,
}

Power :: enum {
	Unknown,
	Battery,
	Plugged_In,
}

Reading :: struct {
	total_memory: int,
	pressure:     Pressure,
	power:        Power,
}

Reader :: struct {
	data:     rawptr,
	read:     proc(data: rawptr) -> Reading,
	interval: time.Duration,
}

THIS :: Reader{nil, read_this, time.Second}

CALM_BEFORE_GROWTH :: 30 * time.Second

Settled :: struct {
	pressure: Pressure,
	since:    time.Tick,
	worst:    Pressure,
}

settle :: proc(settled: ^Settled, measured: Pressure, now: time.Tick) -> Pressure {
	if measured == .Unknown {
		return settled.pressure
	}
	if measured >= settled.pressure {
		settled^ = {measured, now, .Unknown}
		return measured
	}
	settled.worst = max(settled.worst, measured)
	if time.tick_diff(settled.since, now) >= CALM_BEFORE_GROWTH {
		settled^ = {settled.worst, now, .Unknown}
	}
	return settled.pressure
}

State :: struct {
	mutex:   sync.Mutex,
	limits:  Limits,
	power:   Power,
	account: Account,
}

update :: proc(state: ^State, limits: Limits, power: Power) {
	sync.guard(&state.mutex)
	state.limits = limits
	state.power = power
}

limits_now :: proc(state: ^State) -> Limits {
	if state == nil {
		return limits_for(0, .Unknown)
	}
	sync.guard(&state.mutex)
	return state.limits
}

power_now :: proc(state: ^State) -> Power {
	if state == nil {
		return .Unknown
	}
	sync.guard(&state.mutex)
	return state.power
}
