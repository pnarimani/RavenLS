package unit_tests

import "core:testing"

@(test)
calls_that_change_nothing_of_the_callers_keep_the_warning :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

bonus_of :: proc(level: int) -> int {
	total := 0
	values: [4]int
	for i in 0 ..< level {
		total += i
		values[i % 4] = total
	}
	return total + values[0]
}

computed :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	bonus := bonus_of(3)
	return player.health + bonus
}

fill :: proc(out: ^[dynamic]int) {
	append(out, 1)
}

own_memory :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	found: [dynamic]int
	append(&found, 1)
	fill(&found)
	seen := make(map[int]bool)
	seen[1] = true
	item := new(Player)
	item.health = 2
	list := make([]int, 2)
	list[0] = 1
	local: Player
	local.health = 3
	bump(&local.health)
	delete(seen)
	return player.health + found[0]
}

bump :: proc(value: ^int) {
	value^ += 1
}

depth :: proc(level: int) -> int {
	if level == 0 {
		return 0
	}
	return depth(level - 1) + 1
}

recursive :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	levels := depth(3)
	return player.health + levels
}
`)
}

@(test)
reads_before_a_change_keep_the_warning :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

total: int

fire :: proc() {
	total += 1
}

take :: proc(value: int) {
	total += value
}

read_first :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	health := player.health
	fire()
	total = health
	return health
}

as_an_argument :: proc(<warning: passed as 'Player'|player: ^Player|>) {
	take(player.health)
}

written_after :: proc(<warning: passed as 'Player'|player: ^Player|>) {
	total = player.health
}

on_another_path :: proc(<warning: passed as 'Player'|player: ^Player|>, stop: bool) -> int {
	if stop {
		fire()
		return 0
	}
	return player.health
}
`)
}

@(test)
a_change_before_a_read_keeps_the_pointer :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
	values: [4]int,
	other:  ^Player,
}

total:   int
current: Player
hook:    proc()

fire :: proc() {
	total += 1
}

deeply :: proc() {
	fire()
}

recurse :: proc(level: int) {
	if level > 0 {
		recurse(level - 1)
	}
	total = level
}

foreign libc {
	wait_for :: proc(handle: int) ---
}

foreign import libc "system:c"

global_call :: proc(player: ^Player) -> int {
	fire()
	return player.health
}

global_write :: proc(player: ^Player) -> int {
	current.health = 0
	return player.health
}

nested_call :: proc(player: ^Player) -> int {
	deeply()
	return player.health
}

recursive_call :: proc(player: ^Player) -> int {
	recurse(2)
	return player.health
}

value_call :: proc(player: ^Player, callback: proc()) -> int {
	callback()
	return player.health
}

global_value_call :: proc(player: ^Player) -> int {
	hook()
	return player.health
}

waits :: proc(player: ^Player) -> int {
	wait_for(1)
	return player.health
}

same_expression :: proc(player: ^Player) -> int {
	return changed() + player.health
}

changed :: proc() -> int {
	total += 1
	return total
}

loops :: proc(player: ^Player) {
	for i in 0 ..< 2 {
		total := player.health
		fire()
	}
}

ranges :: proc(player: ^Player) {
	for value in player.values {
		fire()
	}
}

deferred :: proc(player: ^Player) -> int {
	defer total = player.health
	fire()
	return 0
}

branches :: proc(player: ^Player, loud: bool) -> int {
	if loud {
		fire()
	}
	return player.health
}

through_a_field :: proc(player: ^Player) -> int {
	player.other.health = 0
	return player.health
}

borrowed_memory :: proc(player: ^Player) -> int {
	players := all_players()
	players[0].health = 0
	return player.health
}

team: [dynamic]Player

all_players :: proc() -> []Player {
	return team[:]
}
`)
}

@(test)
writes_through_another_parameter_need_separate_variables :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

team: [2]Player

separate :: proc(<warning: passed as 'Player'|player: ^Player|>, other: ^Player) -> int {
	other.health = 0
	return player.health
}

through_a_call :: proc(<warning: passed as 'Player'|player: ^Player|>, out: ^int) -> int {
	store(out)
	return player.health
}

store :: proc(out: ^int) {
	out^ = 1
}

elements :: proc(player: ^Player, other: ^Player) -> int {
	other.health = 0
	return player.health
}

same :: proc(player: ^Player, other: ^Player) -> int {
	other.health = 0
	return player.health
}

pointers :: proc(player: ^Player, other: ^Player) -> int {
	other.health = 0
	return player.health
}

main :: proc() {
	hero, villain: Player
	count: int
	_ = separate(&hero, &villain)
	_ = through_a_call(&hero, &count)
	_ = elements(&team[0], &team[1])
	_ = same(&hero, &hero)
	ally := &hero
	_ = pointers(&hero, ally)
}
`)
}

@(test)
a_call_that_cannot_be_rewritten_safely_keeps_the_pointer :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

Hero :: struct {
	using player: Player,
}

verbose: bool

reads_first :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	return player.health
}

may_not_read :: proc(player: ^Player) {
	if verbose {
		_ = player.health
	}
}

reads_late :: proc(player: ^Player) -> int {
	verbose = false
	return player.health
}

sometimes_read :: proc(<warning: passed as 'Player'|player: ^Player|>) {
	if verbose {
		_ = player.health
	}
}

mapped :: proc(player: ^Player) -> int {
	return player.health
}

given_nil :: proc(player: ^Player) -> int {
	return player.health
}

beside :: proc(player: ^Player, amount: int) -> int {
	return player.health + amount
}

level_up :: proc(player: ^Player) -> int {
	player.health += 1
	return 1
}

of_a_subtype :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	return player.health
}

main :: proc() {
	mine: Player
	found := &mine
	players: map[int]Player
	hero: Hero
	_ = reads_first(found)
	may_not_read(found)
	_ = reads_late(found)
	sometimes_read(&mine)
	_ = mapped(&players[0])
	_ = given_nil(nil)
	_ = beside(&mine, level_up(&mine))
	_ = of_a_subtype(&hero) + of_a_subtype(&hero.player)
}
`)
}

@(test)
a_large_value_is_only_reported_when_nothing_is_written :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Small :: struct {
	bytes: [1024]u8,
}

Large :: struct {
	bytes: [32768]u8,
}

total: int

only_read :: proc(<warning: passed as 'Large'|large: ^Large|>) -> u8 {
	return large.bytes[0]
}

small_and_writing :: proc(<warning: passed as 'Small'|small: ^Small|>) {
	total = int(small.bytes[0])
}

large_and_writing :: proc(large: ^Large) {
	total = int(large.bytes[0])
}
`)
}

@(test)
everyday_local_work_keeps_the_warning :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

import "core:slice"

Player :: struct {
	health: int,
	names:  []string,
}

in_an_arena :: proc(<warning: passed as 'Player'|player: ^Player|>, values: []int) -> int {
	context.allocator = context.temp_allocator
	copied := slice.clone(values)
	copied[0] = 1
	return player.health
}

into_an_output :: proc(<warning: passed as 'Player'|player: ^Player|>, out: ^[dynamic]string) {
	for name in player.names {
		append(out, name)
	}
}

main :: proc() {
	hero: Player
	names: [dynamic]string
	into_an_output(&hero, &names)
}
`)
}

@(test)
a_change_that_is_easy_to_miss_keeps_the_pointer :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

Large :: struct {
	bytes: [32768]u8,
}

total: int
all:   [dynamic]Player

fire :: proc() -> int {
	total += 1
	return total
}

in_a_case_value :: proc(player: ^Player, amount: int) -> int {
	switch amount {
	case fire():
		return 0
	case 1:
		return player.health
	}
	return 0
}

through_a_slice_pointer :: proc(player: ^Player, others: ^[]Player) -> int {
	others[0].health = 0
	return player.health
}

indexed_after :: proc(values: ^[4]int) -> int {
	return values[fire() % 4]
}

printed :: proc(large: ^Large) {
	print(large.bytes[0])
}

print :: proc(value: u8) {}

checked :: proc(player: ^Player) {
	assert(player.health > 0)
}

main :: proc() {
	hero: Player
	checked(&all[0])
	found := &hero
	checked(found)
	_ = through_a_slice_pointer(&all[0], nil)
}
`)
}

@(test)
a_value_that_stays_referenced_as_any_keeps_the_pointer :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

import "core:fmt"

Player :: struct {
	health: int,
	name:   string,
}

stored: any
all:    [dynamic]any

keep :: proc(value: any) {
	stored = value
}

returned :: proc(player: ^Player) -> any {
	return player.health
}

assigned :: proc(player: ^Player) {
	stored = player.health
}

declared :: proc(player: ^Player) {
	held: any = player^
	_ = held
}

passed :: proc(player: ^Player) {
	keep(player.health)
}

listed :: proc(player: ^Player) {
	values := []any{player.health}
	_ = values
}

appended :: proc(player: ^Player) {
	append(&all, player.health)
}

printed :: proc(<warning: passed as 'Player'|player: ^Player|>) {
	fmt.println(player.health, player^)
	_ = fmt.tprintf("%s", player.name)
}
`)
}

@(test)
a_write_through_a_used_pointer_field_keeps_the_pointer :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

Team :: struct {
	captain: ^Player,
}

heal :: proc(using team: ^Team) {
	captain.health = 1
}

checked :: proc(player: ^Player, team: ^Team) -> int {
	heal(team)
	return player.health
}

main :: proc() {
	hero: Player
	team: Team
	_ = checked(&hero, &team)
}
`)
}

@(test)
asking_about_the_pointer_itself_keeps_it :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
	items:  [8]int,
}

sized :: proc(player: ^Player) -> int {
	return size_of(player) + player.health
}

aligned :: proc(player: ^Player) -> int {
	return align_of(type_of(player)) + player.health
}

named :: proc(player: ^Player) -> typeid {
	_ = player.health
	return typeid_of(type_of(player))
}

typed :: proc(player: ^Player) -> int {
	other: type_of(player)
	_ = other
	return player.health
}

described :: proc(player: ^Player) -> int {
	info := type_info_of(type_of(player))
	return info.size + player.health
}
`)
}

@(test)
asking_about_the_value_keeps_the_warning :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
	items:  [8]int,
}

sized :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	return size_of(player^) + size_of(player.health) + len(player.items)
}
`)
}
