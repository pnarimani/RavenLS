package index

import "../trace"
import "core:slice"

@(private)
Ranked :: struct {
	using global: Global_Symbol,
	score:        i32,
}

@(private)
Ranking :: struct {
	snapshot: ^Snapshot,
	limit:    int,
	best:     [dynamic]Ranked,
}

@(private)
begin_ranking :: proc(snapshot: ^Snapshot, limit: int) -> Ranking {
	return {snapshot, limit, make([dynamic]Ranked, context.temp_allocator)}
}

@(private)
lowest_useful_score :: #force_inline proc(ranking: ^Ranking) -> i32 {
	return ranking.best[0].score if ranking.limit > 0 && len(ranking.best) == ranking.limit else min(i32) / 2
}

@(private)
rank :: proc(ranking: ^Ranking, candidate: Ranked) {
	if ranking.limit <= 0 || len(ranking.best) < ranking.limit {
		append(&ranking.best, candidate)
		if ranking.limit > 0 {
			raise_last(ranking)
		}
		return
	}
	if candidate.score >= ranking.best[0].score && is_better(ranking.snapshot, candidate, ranking.best[0]) {
		ranking.best[0] = candidate
		lower_first(ranking)
	}
}

@(private)
finish_ranking :: proc(ranking: ^Ranking, allocator := context.allocator) -> []Declaration {
	trace.zone("index: finish ranking")
	context.user_ptr = ranking.snapshot
	slice.sort_by(ranking.best[:], proc(a, b: Ranked) -> bool {
		return is_better((^Snapshot)(context.user_ptr), a, b)
	})
	declarations := make([]Declaration, len(ranking.best), allocator)
	for &declaration, i in declarations {
		found := ranking.best[i]
		declaration = declaration_of(ranking.snapshot.parts[found.part].segment, found.symbol)
	}
	return declarations
}

@(private = "file")
is_better :: proc(snapshot: ^Snapshot, a, b: Ranked) -> bool {
	if a.score != b.score {
		return a.score > b.score
	}
	first, second := snapshot.parts[a.part].segment, snapshot.parts[b.part].segment
	x, y := first.symbols[a.symbol], second.symbols[b.symbol]
	switch compare_names(text_of(first, first.names[x.name]), text_of(second, second.names[y.name])) {
	case .Less:
		return true
	case .Greater:
		return false
	case .Equal:
	}
	path_x, path_y := text_of(first, first.files[x.file].path), text_of(second, second.files[y.file].path)
	return path_x < path_y || path_x == path_y && x.name_start < y.name_start
}

@(private = "file")
raise_last :: proc(ranking: ^Ranking) {
	child := len(ranking.best) - 1
	for child > 0 {
		parent := (child - 1) / 2
		if !is_better(ranking.snapshot, ranking.best[parent], ranking.best[child]) {
			return
		}
		slice.swap(ranking.best[:], parent, child)
		child = parent
	}
}

@(private = "file")
lower_first :: proc(ranking: ^Ranking) {
	parent := 0
	for {
		worst := parent
		for child in parent * 2 + 1 ..= parent * 2 + 2 {
			if child < len(ranking.best) && is_better(ranking.snapshot, ranking.best[worst], ranking.best[child]) {
				worst = child
			}
		}
		if worst == parent {
			return
		}
		slice.swap(ranking.best[:], parent, worst)
		parent = worst
	}
}
