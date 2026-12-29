package machine

import "../trace"
import "core:sync"

Kind :: enum {
	File,
	Table,
	Program,
	Index,
	Board,
}

Evictor :: struct {
	data:  rawptr,
	evict: proc(data: rawptr, excess: int) -> (freed: int),
}

Account :: struct {
	used:     [Kind]int,
	budget:   int,
	evictors: [Kind]Evictor,
}

charge :: proc(account: ^Account, kind: Kind, bytes: int) {
	if account != nil {
		sync.atomic_add(&account.used[kind], bytes)
	}
}

set_used :: proc(account: ^Account, kind: Kind, bytes: int) {
	sync.atomic_store(&account.used[kind], bytes)
}

set_budget :: proc(account: ^Account, budget: int) {
	sync.atomic_store(&account.budget, budget)
}

used_by :: proc(account: ^Account, kind: Kind) -> int {
	return sync.atomic_load(&account.used[kind])
}

total_used :: proc(account: ^Account) -> (total: int) {
	for kind in Kind {
		total += used_by(account, kind)
	}
	return
}

excess_of :: proc(account: ^Account) -> int {
	return total_used(account) - sync.atomic_load(&account.budget)
}

balance :: proc(account: ^Account) {
	if account == nil || excess_of(account) <= 0 {
		return
	}
	trace.zone("machine: balance")
	for {
		freed := 0
		for evictor in account.evictors {
			excess := excess_of(account)
			if excess <= 0 {
				return
			}
			if evictor.evict != nil {
				freed += evictor.evict(evictor.data, excess)
			}
		}
		if freed <= 0 {
			break
		}
	}
	if kept := used_by(account, .Index) + used_by(account, .Board); kept > sync.atomic_load(&account.budget) {
		trace.note("machine: the index and the board alone exceed the budget", kept)
	}
}
