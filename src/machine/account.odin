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
	used:         [Kind]int,
	budget:       int,
	crowding:     int,
	retry_above:  int,
	is_balancing: bool,
	evictors:     [Kind]Evictor,
}

MOST_AT_ONCE :: 32 << 20

@(private = "file")
LEAST_GROWTH_BEFORE_RETRY :: 8 << 20

@(private = "file")
GROWTH_BEFORE_RETRY, SHARE_KEPT_FOR_CACHES :: 16, 4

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
	sync.atomic_store(&account.retry_above, 0)
}

set_crowding :: proc(account: ^Account, bytes: int) {
	if account != nil {
		sync.atomic_store(&account.crowding, bytes)
	}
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
	budget := sync.atomic_load(&account.budget)
	kept := used_by(account, .Index) + used_by(account, .Board)
	allowed := max(budget - kept, budget / SHARE_KEPT_FOR_CACHES)
	over := total_used(account) - kept - allowed
	return max(over, sync.atomic_load(&account.crowding))
}

balance :: proc(account: ^Account) {
	if account != nil && total_used(account) > sync.atomic_load(&account.retry_above) {
		take_back(account, MOST_AT_ONCE)
	}
}

reclaim :: proc(account: ^Account) {
	if account != nil {
		sync.atomic_store(&account.retry_above, 0)
		take_back(account, max(int))
	}
}

@(private = "file")
take_back :: proc(account: ^Account, most: int) {
	if excess_of(account) <= 0 {
		return
	}
	if _, is_first := sync.atomic_compare_exchange_strong(&account.is_balancing, false, true); !is_first {
		return
	}
	defer sync.atomic_store(&account.is_balancing, false)
	trace.zone("machine: take back")
	taken := 0
	for {
		freed := 0
		for evictor in account.evictors {
			excess := min(excess_of(account), most - taken - freed)
			if excess <= 0 {
				return
			}
			if evictor.evict != nil {
				freed += evictor.evict(evictor.data, excess)
			}
		}
		taken += freed
		if freed <= 0 {
			break
		}
	}
	budget := sync.atomic_load(&account.budget)
	growth := max(budget / GROWTH_BEFORE_RETRY, LEAST_GROWTH_BEFORE_RETRY)
	sync.atomic_store(&account.retry_above, total_used(account) + growth)
	if kept := used_by(account, .Index) + used_by(account, .Board); kept > budget {
		trace.note("machine: the index and the board alone exceed the budget", kept)
	}
}
