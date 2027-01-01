package unit_tests

import "../../src/workspace"
import "../testkit"
import "core:encoding/json"
import "core:math/rand"
import "core:strings"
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

@(private = "file")
Writer :: struct {
	text:      strings.Builder,
	newline:   string,
	is_spread: bool,
	members:   int,
}

@(private = "file")
write_gap :: proc(writer: ^Writer) {
	switch rand.int_max(8) {
	case 0:
		strings.write_string(&writer.text, " /* a, } note */")
	case 1:
		if writer.is_spread {
			strings.write_string(&writer.text, " // \"note\": {,}")
			strings.write_string(&writer.text, writer.newline)
		}
	case 2:
		strings.write_string(&writer.text, "  ")
	case 3:
		if writer.is_spread {
			strings.write_string(&writer.text, " /* over")
			strings.write_string(&writer.text, writer.newline)
			strings.write_string(&writer.text, "two lines */")
		}
	}
}

@(private = "file")
write_break :: proc(writer: ^Writer, depth: int) {
	if writer.is_spread && rand.int_max(8) != 0 {
		strings.write_string(&writer.text, writer.newline)
		for _ in 0 ..< depth {
			strings.write_byte(&writer.text, '\t')
		}
	}
}

@(private = "file")
write_object :: proc(writer: ^Writer, depth: int, names: []string) {
	strings.write_byte(&writer.text, '{')
	write_gap(writer)
	for name, i in names {
		write_break(writer, depth + 1)
		write_gap(writer)
		strings.write_string(&writer.text, name)
		write_gap(writer)
		strings.write_byte(&writer.text, ':')
		write_gap(writer)
		switch name {
		case `"collections"`:
			write_object(writer, depth + 1, random_names({`"engine"`, `art`, `'net'`}))
		case `"engine"`, `art`, `'net'`, `"odin_root"`, `target`:
			strings.write_string(&writer.text, `"a}, // b"`)
		case `"check_flags"`, `"exclude"`:
			strings.write_string(&writer.text, `["x", "]",]`)
		}
		write_gap(writer)
		if i + 1 < len(names) || rand.int_max(3) == 0 {
			strings.write_byte(&writer.text, ',')
			write_gap(writer)
		}
	}
	write_break(writer, depth)
	strings.write_byte(&writer.text, '}')
}

@(private = "file")
random_names :: proc(from: []string) -> []string {
	chosen := make([dynamic]string)
	for name in from {
		if rand.int_max(2) == 0 {
			append(&chosen, name)
		}
	}
	rand.shuffle(chosen[:])
	return chosen[:]
}

@(private = "file")
keeps_every_byte :: proc(before, after: string) -> bool {
	at := 0
	for i in 0 ..< len(before) {
		for at < len(after) && after[at] != before[i] {
			at += 1
		}
		if at == len(after) {
			return false
		}
		at += 1
	}
	return true
}

@(test)
random_settings_files_gain_the_collection_and_lose_nothing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	rand.reset(1)
	Config :: struct {
		collections: map[string]string,
	}
	for _ in 0 ..< 20_000 {
		writer := Writer {
			newline   = "\r\n" if rand.int_max(2) == 0 else "\n",
			is_spread = rand.int_max(4) != 0,
		}
		if rand.int_max(5) == 0 {
			strings.write_string(&writer.text, "\ufeff")
		}
		write_gap(&writer)
		write_object(&writer, 0, random_names({`"collections"`, `"odin_root"`, `target`, `"check_flags"`, `"exclude"`}))
		write_gap(&writer)
		before := strings.to_string(writer.text)

		after, outcome := workspace.add_collection(before, "kit", "libs/kit")
		if outcome != .Added {
			testing.expectf(t, false, "%v for %q", outcome, before)
			return
		}
		config: Config
		error := json.unmarshal_string(after, &config, .JSON5)
		is_right := error == nil && config.collections["kit"] == "libs/kit" && keeps_every_byte(before, after)
		if writer.newline == "\r\n" {
			is_right &&= strings.count(after, "\n") == strings.count(after, "\r\n")
		} else {
			is_right &&= !strings.contains_rune(after, '\r')
		}
		if !is_right {
			testing.expectf(t, false, "%v\nbefore %q\nafter  %q", error, before, after)
			return
		}
		free_all(context.temp_allocator)
	}
}

@(test)
a_line_comment_ends_where_the_server_ends_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Config :: struct {
		collections: map[string]string,
	}
	for ending in ([]string{"\u2028", "\u2029", "\r"}) {
		for before in ([]string{
			"{\n\t\"collections\": {\n\t\t\"engine\": \"e\" // ours$}\n}\n",
			"{\n\t\"collections\": {\n\t\t\"engine\": \"e\", // ours$\t}\n}\n",
			"{\n\t\"target\": \"\" // ours$}\n",
		}) {
			content, _ := strings.replace_all(before, "$", ending)
			after, outcome := workspace.add_collection(content, "kit", "libs/kit")
			testing.expectf(t, outcome == .Added, "%v for %q", outcome, content)
			config: Config
			error := json.unmarshal_string(after, &config, .JSON5)
			testing.expectf(t, error == nil && config.collections["kit"] == "libs/kit", "%v: %q", error, after)
		}
	}
}

@(test)
a_text_that_would_not_be_read_back_is_not_returned :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	edited, outcome := workspace.add_collection("{}", "kit", "libs/\xff")
	testing.expect_value(t, outcome, workspace.Config_Edit.Unwritable)
	testing.expect_value(t, edited, "")
}

@(private = "file")
expect_attribute :: proc(t: ^testing.T, before, after: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	edited, outcome := workspace.add_custom_attribute(before, "hot", context.temp_allocator)
	testing.expect_value(t, outcome, workspace.Config_Edit.Added, loc = loc)
	testing.expectf(t, edited == after, "expected:\n%q\nactual:\n%q", after, edited, loc = loc)
}

@(test)
the_list_of_custom_attributes_is_made_when_there_is_none :: proc(t: ^testing.T) {
	expect_attribute(t, "{}", `{"custom_attributes": ["hot"]}`)
	expect_attribute(t, workspace.EMPTY_CONFIG, "{\n\t\"custom_attributes\": [\"hot\"]\n}\n")
	expect_attribute(t, "{\r\n  \"target\": \"\"\r\n}\r\n", "{\r\n  \"target\": \"\",\r\n  \"custom_attributes\": [\"hot\"]\r\n}\r\n")
	expect_attribute(t, `{"custom_attributes": null}`, `{"custom_attributes": ["hot"]}`)
}

@(test)
a_custom_attribute_is_added_to_the_list_that_is_there :: proc(t: ^testing.T) {
	expect_attribute(t, `{"custom_attributes": []}`, `{"custom_attributes": ["hot"]}`)
	expect_attribute(t, `{"custom_attributes": ["cold"], "target": ""}`, `{"custom_attributes": ["cold", "hot"], "target": ""}`)
	expect_attribute(t, `{"custom_attributes": ["cold", ]}`, `{"custom_attributes": ["cold", "hot", ]}`)
	expect_attribute(t, "{\n\t\"custom_attributes\": []\n}\n", "{\n\t\"custom_attributes\": [\"hot\"]\n}\n")
	expect_attribute(t, "{\n\t\"custom_attributes\": [\n\t]\n}\n", "{\n\t\"custom_attributes\": [\n\t\t\"hot\"\n\t]\n}\n")
	expect_attribute(t, "{\n\t\"custom_attributes\": [\n\t\t\"cold\" // ours\n\t]\n}\n", "{\n\t\"custom_attributes\": [\n\t\t\"cold\", // ours\n\t\t\"hot\"\n\t]\n}\n")
	expect_attribute(t, "{\n\t\"custom_attributes\": [\n\t\t\"cold\",\n\t]\n}\n", "{\n\t\"custom_attributes\": [\n\t\t\"cold\",\n\t\t\"hot\",\n\t]\n}\n")
}

@(test)
a_custom_attribute_that_cannot_be_added_leaves_the_file_alone :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for c in ([]struct {content: string, outcome: workspace.Config_Edit}{
		{`{"custom_attributes": ["hot"]}`, .Present},
		{`{"custom_attributes": `, .Unreadable},
		{`{"custom_attributes": {}}`, .Unreadable},
		{`{"custom_attributes": 3}`, .Unreadable},
	}) {
		edited, outcome := workspace.add_custom_attribute(c.content, "hot", context.temp_allocator)
		testing.expectf(t, outcome == c.outcome && edited == "", "%q gives %v %q", c.content, outcome, edited)
	}
}
