package unit_tests

import "../../src/index"
import "../../src/request"
import "../../src/services/indexing"
import "../../src/snapshot"
import "../testkit"
import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
STEPS :: 40
@(private = "file")
SEEDS :: [?]u64{1, 2, 3}
@(private = "file")
LONGEST_RUN :: 20 * time.Second

@(private = "file")
NAMES := []string{"alpha", "beta", "gamma", "Delta", "Epsilon"}
@(private = "file")
FOLDERS := []string{"", "a", "a/b", "a/b/c", "d", "lib", "lib/x", ".hidden"}
@(private = "file")
FILES := []string{"one.odin", "two.odin", "three_windows.odin", ".copy.odin"}
@(private = "file")
SETTINGS := []string {
	`{{"odin_root": %q}}`,
	`{{"odin_root": %q, "collections": {{"l": "lib"}}}}`,
	`{{"odin_root": %q, "target": "windows_amd64"}}`,
	`{{"odin_root": %q, "defines": {{"CHEATS": true}}}}`,
}

@(private = "file")
everything_in_index :: proc(ctx: ^request.Context, params: struct {}) -> []string {
	lines := make([dynamic]string)
	if ctx.view.index == nil || !index.covers(ctx.view.index, ctx.view.root) {
		return nil
	}
	for pkg in index.packages(ctx.view.index, "") {
		append(&lines, fmt.aprintf("%v", pkg))
		for declaration in index.declarations_in_package(ctx.view.index, pkg.directory) {
			append(&lines, fmt.aprintf("%v", declaration))
		}
	}
	for type in ([]string{"int", "i32", "string"}) {
		for found in index.procedures_accepting(ctx.view.index, {type = type}) {
			append(&lines, fmt.aprintf("%s takes %s: %s %v %v", found.name, type, found.path, found.fit, found.adjustment))
		}
	}
	for name in NAMES {
		files, _ := snapshot.files_mentioning(ctx.view, name)
		for file in files {
			append(&lines, fmt.aprintf("%s is in %s %v %v", name, file.path, file.is_active, file.is_generic))
		}
	}
	slice.sort(lines[:])
	return lines[:]
}

@(private = "file")
READERS := []request.Method{request.method("test/everythingInIndex", everything_in_index)}

@(private = "file")
random_code :: proc() -> string {
	code := strings.builder_make()
	if rand.float32() < 0.1 {
		strings.write_string(&code, "#+build windows\n")
	}
	if rand.float32() < 0.1 {
		strings.write_string(&code, "#+private\n")
	}
	strings.write_string(&code, "package game\n\n")
	for _ in 0 ..< rand.int_max(6) {
		name, other := rand.choice(NAMES), rand.choice(NAMES)
		switch rand.int_max(8) {
		case 0:
			fmt.sbprintf(&code, "%s :: proc(value: int) {{ %s() }}\n", name, other)
		case 1:
			fmt.sbprintf(&code, "%s :: struct {{ using base: %s }}\n", name, other)
		case 2:
			fmt.sbprintf(&code, "%s :: int\n", name)
		case 3:
			fmt.sbprintf(&code, "group :: proc{{%s, %s}}\n", name, other)
		case 4:
			fmt.sbprintf(&code, "when CHEATS {{ %s :: 1 }} else {{ %s :: proc(value: string) {{}} }}\n", name, other)
		case 5:
			fmt.sbprintf(&code, "%s :: proc(value: string) {{\n\thalf := {{\n", name)
		case 6:
			fmt.sbprintf(&code, "%s: map[string]int\n", name)
		case 7:
			fmt.sbprintf(&code, "%s :: proc(value: %s) {{}}\n", name, other)
		}
	}
	return strings.to_string(code)
}

@(private = "file")
random_open_document :: proc(client: ^testkit.Client) -> string {
	paths, _ := slice.map_keys(client.documents)
	slice.sort(paths)
	return rand.choice(paths) if len(paths) > 0 else ""
}

@(private = "file")
take_random_step :: proc(client: ^testkit.Client) -> string {
	folder := rand.choice(FOLDERS)
	path := testkit_path(folder, rand.choice(FILES))
	document := random_open_document(client)
	action := rand.int_max(16)
	switch action {
	case 0 ..= 2:
		testkit.change_on_disk(client, path, random_code())
		return fmt.aprintf("write %s", path)
	case 3:
		_ = os.remove(testkit.path_in(client.directory, path))
		testkit.tell_changed_on_disk(client, path)
		return fmt.aprintf("remove %s", path)
	case 4 ..= 5:
		if path not_in client.documents {
			testkit.open_document(client, path, random_code())
			return fmt.aprintf("open %s", path)
		}
	case 6 ..= 10:
		if document != "" {
			if action <= 8 {
				testkit.change_document(client, document, random_code())
				return fmt.aprintf("type in %s", document)
			}
			testkit.close_document(client, document)
			return fmt.aprintf("close %s", document)
		}
	case 11:
		from, to := rand.choice([]string{"a", "d", "a/b"}), rand.choice([]string{"moved", "d", "a", "a/b"})
		if !strings.has_prefix(to, from) && !os.exists(testkit.path_in(client.directory, to)) {
			_ = os.rename(testkit.path_in(client.directory, from), testkit.path_in(client.directory, to))
			testkit.tell_changed_on_disk(client, from)
			testkit.tell_changed_on_disk(client, to)
			return fmt.aprintf("move %s to %s", from, to)
		}
	case 12:
		if folder != "" {
			_ = os.remove_all(testkit.path_in(client.directory, folder))
			testkit.tell_changed_on_disk(client, folder)
			return fmt.aprintf("remove folder %s", folder)
		}
	case 13:
		testkit.write_file(client.directory, "a/b/nested.odin", random_code())
		for changed in ([]string{"a", "a/b", "a/b/nested.odin"}) {
			testkit.tell_changed_on_disk(client, changed)
		}
		return "write inside of folders"
	case 14:
		if document != "" {
			testkit.save_document(client, document)
			return fmt.aprintf("save %s", document)
		}
	case 15:
		number := rand.int_max(len(SETTINGS))
		testkit.change_on_disk(client, "ravenls.json5", settings_number(number))
		return fmt.aprintf("use settings %d", number)
	}
	return ""
}

@(private = "file")
settings_number :: proc(number: int) -> string {
	return fmt.aprintf(SETTINGS[number], testkit.fixture_root())
}

@(private = "file")
testkit_path :: proc(folder, name: string) -> string {
	return name if folder == "" else fmt.aprintf("%s/%s", folder, name)
}

@(private = "file")
differences :: proc(ours, fresh: []string) -> string {
	lines := strings.builder_make()
	for line in ours {
		if !slice.contains(fresh, line) {
			fmt.sbprintfln(&lines, "only after the changes: %s", line)
		}
	}
	for line in fresh {
		if !slice.contains(ours, line) {
			fmt.sbprintfln(&lines, "only in a fresh index: %s", line)
		}
	}
	return strings.to_string(lines)
}

@(private = "file")
expect_like_fresh :: proc(client: ^testkit.Client, options: testkit.Options, history: []string) -> bool {
	fresh := testkit.connect_in_process(client.t, nil, options, client.directory)
	testkit.initialize(fresh, options)
	defer testkit.disconnect(fresh)
	for path, document in client.documents {
		testkit.open_document(fresh, path, document.text)
	}
	started := time.tick_now()
	ours, theirs: []string
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		ours, _ = testkit.request_result(client, "test/everythingInIndex", struct {}{}, []string)
		theirs, _ = testkit.request_result(fresh, "test/everythingInIndex", struct {}{}, []string)
		if len(ours) > 0 && slice.equal(ours, theirs) {
			return true
		}
		time.sleep(time.Millisecond)
	}
	testing.expectf(client.t, false, "after these steps:\n%s\n%s", strings.join(history, "\n"), differences(ours, theirs))
	return false
}

@(test)
random_changes_leave_the_same_index_as_a_fresh_server :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := service_options({indexing.SERVICE}, {{methods = READERS}})
	started := time.tick_now()
	for seed in SEEDS {
		state := rand.create_u64(seed)
		context.random_generator = rand.default_random_generator(&state)
		client := connect(t, "package game\n\nstart :: 1\n", options)
		defer testkit.disconnect(client)
		testkit.change_on_disk(client, "ravenls.json5", settings_number(0))
		history := make([dynamic]string)
		append(&history, fmt.aprintf("seed %d", seed))
		for _ in 0 ..< STEPS {
			for _ in 0 ..= rand.int_max(8) {
				if step := take_random_step(client); step != "" {
					append(&history, step)
				}
			}
			if !expect_like_fresh(client, options, history[:]) {
				return
			}
			if time.tick_since(started) > LONGEST_RUN {
				return
			}
		}
	}
}
