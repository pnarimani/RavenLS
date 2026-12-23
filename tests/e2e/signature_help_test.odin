package e2e_tests

import "core:testing"

@(test)
signature_help_selects_the_overload_of_an_unclosed_call :: proc(t: ^testing.T) {
	source := `
package game

area_circle :: proc(radius: f32) -> f32 { return radius }
area_rect :: proc(width, height: int) -> int { return width * height }
area :: proc{area_circle, area_rect}

main :: proc() {
	size := area(2, <|>
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_signatures(client, source, `
  area_circle(radius: f32) -> f32
> area_rect(width: int, <|height: int|>) -> int`)
}
