package unit_tests

import "core:testing"

@(test)
imports_keep_their_order_by_default :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

import "core:os"
import "core:fmt"
`)
}

@(test)
sorting_imports_is_an_option :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

-import "core:strings"
-import   "core:fmt" // prints
-import rl "vendor:raylib"
+import "core:fmt" // prints
 import "core:os"
+import "core:strings"
+import rl "vendor:raylib"

-import "../audio"
 import "../assets"
+import "../audio"

-a  := 1
+a := 1
=== ravenls.json5
 {"format": {"sort_imports": true}}
`)
}

@(test)
imports_with_attributes_and_comments_between_them_are_not_mixed :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
=== main.odin
package game

import "core:strings"
@(require)
import "core:mem"
import "core:fmt"
// for windows
import "base:runtime"
// ravenls: format off
import "core:time"
import "core:sync"
=== ravenls.json5
{"format": {"sort_imports": true}}
`)
}
