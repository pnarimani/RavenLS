package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
TYPES :: `
package game

import "core:strings"

Direction :: enum { North, South }
Directions :: bit_set[Direction]
Vector :: struct { x, y: f32 }
Weapon :: struct { damage: int, names: []string }
Entity :: struct { using position: Vector, health: int, facing: Direction, allowed: Directions, weapon: ^Weapon, on_hit: proc(entity: ^Entity, amount: int) -> bool }
Shape :: union { Vector, Entity }

heal :: proc(entity: ^Entity, amount: int, force := false) -> bool { return true }
find :: proc(name: string) -> (entity: ^Entity, ok: bool) { return }
entities: [dynamic]Entity

main :: proc(player: ^Entity, shape: Shape) {
	`

@(private = "file")
expect_while_typing :: proc(t: ^testing.T, code: string, unknown: []string = nil, loc := #caller_location) {
	client := testkit.start_in_process_server(t, nil, testkit.default_options(), loc)
	defer testkit.stop_server(client, loc)
	expect_completions_while_typing(client, testkit.join_source(TYPES, "<sel|", code, "|>\n}\n\nafter :: proc(enemy: ^Entity) {\n\tenemy.health += 1\n}\n"), unknown, loc)
}

@(test)
every_name_is_offered_from_its_first_letter_on :: proc(t: ^testing.T) {
	expect_while_typing(t, "player.health += heal(player, player.weapon.damage)")
	expect_while_typing(t, "if player.facing == .North && player.health > 3 {\n\t\tplayer.weapon.damage = 3\n\t}")
	expect_while_typing(t, "if enemy, ok := find(\"bat\"); ok && enemy.health > 0 {\n\t\theal(enemy, amount = enemy.health, force = true)\n\t}", {"enemy", "ok"})
	expect_while_typing(t, "for entity in entities {\n\t\tif entity.facing in entity.allowed do continue\n\t\theal(player, entity.health)\n\t}", {"entity"})
	expect_while_typing(t, "for &entity, i in entities {\n\t\tentity.position.x = f32(player.health)\n\t}", {"entity", "i"})
	expect_while_typing(t, "for i := 0; i < player.health; i += player.weapon.damage {\n\t\theal(player, i)\n\t}", {"i"})
	expect_while_typing(t, "switch player.facing {\n\tcase .North:\n\t\theal(player, 3)\n\tcase .South:\n\t\treturn\n\t}")
	expect_while_typing(t, "switch value in shape {\n\tcase Vector:\n\t\tplayer.x = value.y\n\tcase Entity:\n\t\tplayer.health = value.health\n\t}", {"value"})
	expect_while_typing(t, "copy := Entity{health = player.health, facing = .South, allowed = {.North, .South}, weapon = &Weapon{damage = 3}}", {"copy"})
	expect_while_typing(t, "copies := []Entity{{health = 3}, {facing = .North}}", {"copies"})
	expect_while_typing(t, "list: [dynamic]Entity\n\tappend(&list, player^)\n\tlist[0].health = len(list)", {"list"})
	expect_while_typing(t, "size: Vector = {player.x, player.y}\n\tsize.x = size.y", {"size"})
	expect_while_typing(t, "ages: map[string]Weapon\n\tif weapon, ok := ages[\"a\"]; ok {\n\t\tweapon.damage += 1\n\t}", {"ages", "weapon", "ok"})
	expect_while_typing(t, "callback := proc(entity: ^Entity) -> int {\n\t\treturn entity.health\n\t}\n\tcallback(player)", {"callback", "entity"})
	expect_while_typing(t, "if player.health > 0 {\n\t\theal(player, 1)\n\t} else if player.facing == .South {\n\t\treturn\n\t} else {\n\t\tpanic(\"a\")\n\t}")
	expect_while_typing(t, "defer if player.health > 0 do heal(player, 1)")
	expect_while_typing(t, "x := player.health if player.facing == .North else player.weapon.damage", {"x"})
	expect_while_typing(t, "#partial switch player.facing {\n\tcase .South:\n\t}")
	expect_while_typing(t, "when ODIN_DEBUG {\n\t\theal(player, 3)\n\t}")
	expect_while_typing(t, "outer: for {\n\t\tfor {\n\t\t\tbreak outer\n\t\t}\n\t}", {"outer"})
	expect_while_typing(t, "player->on_hit(player.health)")
	expect_while_typing(t, "text := strings.to_upper(\"a\", context.allocator)", {"text"})
	expect_while_typing(t, "Local :: struct {\n\t\towner: ^Entity,\n\t\tkinds: map[Direction]strings.Builder,\n\t}\n\tlocal: Local\n\tlocal.owner.health = 1", {"Local", "owner", "kinds", "local"})
	expect_while_typing(t, "damage := (shape.(Entity) or_else Entity{}).health", {"damage"})
	expect_while_typing(t, "ok := heal(find(\"a\") or_return, 1)", {"ok"})
	expect_while_typing(t, "assert(player != nil && player.weapon.names[player.health] == \"a\")")
	expect_while_typing(t, "facing := cast(Direction)player.health\n\tother := transmute(u32)player.x", {"facing", "other"})
}
