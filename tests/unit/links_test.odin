package unit_tests

import "core:testing"

@(test)
imports_link_to_the_main_file_of_the_package :: proc(t: ^testing.T) {
	expect_links(t, `
=== game/main.odin
package game

import "<link: odin/core/strings/strings.odin|core:strings|>"
import js "<link: odin/core/encoding/json/json.odin|core:encoding/json|>"
@(require) import _ "<link: shapes/doc.odin|../shapes|>"
import "<link: game/player/a.odin|player|>"
import "<link: engine/render/render.odin|engine:render|>"
import "core:nothing"
import "nowhere:strings"
import "core:"
import ""
import "/tmp"
=== shapes/area.odin
package shapes
=== shapes/doc.odin
package shapes
=== game/player/b.odin
package player
=== game/player/a.odin
package player
=== engine/render/render.odin
package render
=== engine/render/a.odin
package render
`, settings = `"collections": {"engine": "engine"}`)
}

@(test)
foreign_imports_link_to_libraries_but_not_to_the_system :: proc(t: ^testing.T) {
	expect_links(t, `
package game

foreign import a "<link: libs/a.lib|libs/a.lib|>"
foreign import b "system:b"
when ODIN_OS == .Windows {
	foreign import c {
		"system:c.lib",
		"<link: libs/a.lib|./libs/a.lib|>",
	}
} else {
	foreign import c "libs/missing.a"
}
foreign import d {
	"<link: libs/a.lib|libs/a.lib|>" when ODIN_DEBUG else "<link: libs/b.lib|libs/b.lib|>",
}
=== libs/a.lib
=== libs/b.lib
`)
}

@(test)
loaded_files_and_directories_link :: proc(t: ^testing.T) {
	expect_links(t, `
package game

LOGO :: #load("<link: assets/logo é.png|assets/logo é.png|>")
TEXT := #load("<link: assets/a.txt|res:a.txt|>", string) or_else ""
main :: proc() {
	files := #load_directory("<link: assets|assets|>")
	hash := #load_hash("<link: assets/a.txt|assets/a.txt|>", "crc32")
	when #exists("<link: assets/a.txt|assets/\x61.txt|>") {
		use(#load("assets/missing.txt"))
	}
	when #exists("assets\\a.txt") {}
	fmt.println("assets/a.txt")
	#load(NAME)
	#hash("assets/a.txt", "crc32")
}
=== assets/logo é.png
=== assets/a.txt
`, settings = `"collections": {"res": "assets"}`)
}

@(test)
a_closed_file_links_from_inside_of_procedures :: proc(t: ^testing.T) {
	expect_links(t, `
package game

main :: proc() {
	show :: proc() { use(#load("<link: a.txt|a.txt|>")) }
}
=== a.txt
`, is_open = false)
}
