package unit_tests

import "../../src/workspace"
import "../testkit"
import "core:testing"

@(private = "file")
expect_added :: proc(t: ^testing.T, diff: string, name := "kit", path := "libs/kit", loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(diff)
	if !testing.expectf(t, problem == "", "the diff is malformed: %s", problem, loc = loc) {
		return
	}
	expect_text(t, change.before[0].source.text, change.after[0].source.text, name, path, loc)
}

@(private = "file")
expect_text :: proc(t: ^testing.T, before, after: string, name := "kit", path := "libs/kit", loc := #caller_location) {
	context.allocator = context.temp_allocator
	edited, outcome := workspace.add_collection(before, name, path, context.temp_allocator)
	testing.expect_value(t, outcome, workspace.Config_Edit.Added, loc = loc)
	testing.expectf(t, edited == after, "expected:\n%q\nactual:\n%q", after, edited, loc = loc)
}

@(private = "file")
expect_outcome :: proc(t: ^testing.T, content: string, expected: workspace.Config_Edit, loc := #caller_location) {
	context.allocator = context.temp_allocator
	_, outcome := workspace.add_collection(content, "kit", "libs/kit", context.temp_allocator)
	testing.expectf(t, outcome == expected, "%q gives %v instead of %v", content, outcome, expected, loc = loc)
}

@(test)
a_collection_is_added_to_an_empty_object :: proc(t: ^testing.T) {
	expect_added(t, `
-{}
+{"collections": {"kit": "libs/kit"}}
`)
	expect_added(t, `
 {
+	"collections": {"kit": "libs/kit"}
 }
`)
	expect_added(t, `
 {
 	// nothing is set yet
+	"collections": {"kit": "libs/kit"}
 }
`)
}

@(test)
a_collections_member_is_added_after_the_other_settings :: proc(t: ^testing.T) {
	expect_added(t, `
 {
 	// where Odin is
-	"odin_root": "../odin", // next to this folder
+	"odin_root": "../odin", // next to this folder
 	/* what is checked */
-	"check_flags": ["-vet", "}"]
+	"check_flags": ["-vet", "}"],
+	"collections": {"kit": "libs/kit"}
 	// the end
 }
`)
	expect_added(t, `
 {
-	"exclude": ["build"] /* never */
+	"exclude": ["build"], /* never */
+	"collections": {"kit": "libs/kit"}
 }
`)
}

@(test)
a_collection_joins_the_others_on_one_line :: proc(t: ^testing.T) {
	expect_added(t, `
 {
-	"collections": {"engine": "engine"},
+	"collections": {"engine": "engine", "kit": "libs/kit"},
 	"target": "windows_amd64"
 }
`)
	expect_added(t, `
-{"collections": {"engine": "engine",}, "target": "windows_amd64"}
+{"collections": {"engine": "engine", "kit": "libs/kit",}, "target": "windows_amd64"}
`)
	expect_added(t, `
-{"target": "windows_amd64"}
+{"target": "windows_amd64", "collections": {"kit": "libs/kit"}}
`)
	expect_added(t, `
-{"collections": {}}
+{"collections": {"kit": "libs/kit"}}
`)
}

@(test)
a_collection_joins_the_others_on_their_own_lines :: proc(t: ^testing.T) {
	expect_added(t, `
 {
 	"collections": {
-		"engine": "engine" // ours
+		"engine": "engine", // ours
+		"kit": "libs/kit"
 	}
 }
`)
	expect_added(t, `
 {
     "collections": {
         "engine": "engine",
+        "kit": "libs/kit",
     },
 }
`)
	expect_added(t, `
 {
 	"collections": {
+		"kit": "libs/kit"
 	}
 }
`)
	expect_added(t, `
 {
-	"collections": {
-		"engine": "engine"}
+	"collections": {
+		"engine": "engine",
+		"kit": "libs/kit"}
 }
`)
	expect_added(t, `
 {
 	"collections": {
-		"engine": "engine" /* spans
+		"engine": "engine", /* spans
 		two lines */
+		"kit": "libs/kit"
 	}
 }
`)
}

@(test)
a_collection_replaces_an_empty_value_and_keeps_other_spellings :: proc(t: ^testing.T) {
	expect_added(t, `
-{"collections": null}
+{"collections": {"kit": "libs/kit"}}
`)
	expect_added(t, `
-{collections: {'engine': 'engine'}}
+{collections: {'engine': 'engine', "kit": "libs/kit"}}
`)
}

@(test)
line_ends_and_a_byte_order_mark_stay :: proc(t: ^testing.T) {
	expect_text(t, "{\r\n\t\"odin_root\": \"o\"\r\n}\r\n", "{\r\n\t\"odin_root\": \"o\",\r\n\t\"collections\": {\"kit\": \"libs/kit\"}\r\n}\r\n")
	expect_text(t, "\ufeff{\r\n}\r\n", "\ufeff{\r\n\t\"collections\": {\"kit\": \"libs/kit\"}\r\n}\r\n")
	expect_text(t, "\ufeff{\"target\": \"a\"}", "\ufeff{\"target\": \"a\", \"collections\": {\"kit\": \"libs/kit\"}}")
}

@(test)
names_and_paths_are_written_as_json_strings :: proc(t: ^testing.T) {
	expect_text(t, `{}`, `{"collections": {"my kit": "my libs/kït \"2\""}}`, "my kit", `my libs/kït "2"`)
}

@(test)
a_file_that_has_the_collection_or_cannot_be_read_is_left_alone :: proc(t: ^testing.T) {
	expect_outcome(t, `{"collections": {"kit": "elsewhere"}}`, .Present)
	for content in ([]string{
		"",
		"  \n",
		"// only a comment\n",
		"null",
		"[]",
		`{"collections": {`,
		`{"collections": []}`,
		`{"collections": "kit"}`,
		`{"collections": {}, "collections": {}}`,
		`{"a": 1} }`,
		`{broken`,
		`{"target": 5}`,
	}) {
		expect_outcome(t, content, .Unreadable)
	}
	expect_outcome(t, `{"unknown": 1}`, .Added)
}
