package bench

import "../src/machine"
import "core:time"

START :: 100 * time.Millisecond
FIRST_REQUEST :: 10 * time.Millisecond
INDEX :: 200 * time.Millisecond

QUICK :: 5 * time.Millisecond
MEMBERS :: 8 * time.Millisecond
HELPFUL :: 10 * time.Millisecond
JUMP :: 15 * time.Millisecond
WHOLE_FILE :: 20 * time.Millisecond
MISTAKE :: 500 * time.Millisecond
SEARCH :: time.Second

LOW_MEMORY :: 20 * time.Millisecond
MOST_WHILE_LOW :: 300 << 20

most_while_plenty :: proc() -> int {
	total := machine.THIS.read(nil).total_memory
	return clamp(total / 8, machine.LEAST_FOR_CACHES, machine.MOST_FOR_CACHES)
}
