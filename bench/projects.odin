package bench

import "../src/sema"
import "../src/snapshot"
import "../src/syntax"
import "../src/workspace"
import "../tests/testkit"
import "core:fmt"
import "core:strings"
import "core:time"

GRAPHICS_PROJECT :: Benchmark{"a request in a project with raylib and vulkan", Latency{3 * time.Millisecond, 500, resolve_with_graphics}}
DARWIN_PROJECT :: Benchmark{"a request in a project with darwin frameworks", Latency{3 * time.Millisecond, 500, resolve_with_darwin}}
ANDROID_PROJECT :: Benchmark{"a request in a project with android/java", Latency{3 * time.Millisecond, 500, resolve_with_android}}
GRAPHICS_MEMORY :: Benchmark{"memory of a project with raylib and vulkan", Memory{PROJECT_MEMORY, proc() {fill_memory(resolve_with_graphics)}}}
DARWIN_MEMORY :: Benchmark{"memory of a project with darwin frameworks", Memory{PROJECT_MEMORY, proc() {fill_memory(resolve_with_darwin)}}}
ANDROID_MEMORY :: Benchmark{"memory of a project with android/java", Memory{PROJECT_MEMORY, proc() {fill_memory(resolve_with_android)}}}

@(private = "file")
PROJECT_MEMORY :: 180 << 20

GRAPHICS_IMPORTS :: `package app

import "core:encoding/json"
import "core:fmt"
import "core:math/linalg"
import "core:net"
import "core:os"
import "core:slice"
import "core:strings"
import "vendor:glfw"
import rl "vendor:raylib"
import vk "vendor:vulkan"
`

GRAPHICS_CODE :: `
State_% :: struct { camera: rl.Camera3D, device: vk.Device, instance: vk.Instance, window: glfw.WindowHandle }

draw_% :: proc(state: ^State_%, names: []string) {
	rl.DrawCube(state.camera.position, 1, 2, 3, rl.RED)
	info: vk.DeviceCreateInfo
	info.sType = .DEVICE_CREATE_INFO
	vk.CreateDevice(nil, &info, nil, &state.device)
	joined := strings.join(names, ",")
	fmt.println(joined, linalg.normalize(state.camera.position))
	data, err := json.marshal(state.camera)
	_ = os.write_entire_file("a", data)
	sorted := slice.clone(names)
	slice.sort(sorted)
	socket: net.TCP_Socket
	net.close(socket)
	glfw.PollEvents()
}
`

DARWIN_IMPORTS :: `package app

import "core:fmt"
import "core:strings"
import "vendor:darwin/AVFoundation"
import "vendor:darwin/AppKit"
import NS "core:sys/darwin/Foundation"
import "vendor:darwin/Metal"
import "vendor:darwin/MetalKit"
import "vendor:darwin/QuartzCore"
`

DARWIN_CODE :: `
State_% :: struct { device: ^Metal.Device, view: ^MetalKit.View, layer: ^QuartzCore.MetalLayer, app: ^AppKit.Application }

draw_% :: proc(state: ^State_%, names: []string) {
	queue := state.device->newCommandQueue()
	buffer := queue->commandBuffer()
	drawable := state.layer->nextDrawable()
	title := NS.String.alloc()->initWithOdinString("a")
	state.app->run()
	length := title->length()
	fmt.println(length, strings.join(names, ","), drawable)
	buffer->commit()
}
`

ANDROID_IMPORTS :: `package app

import "core:fmt"
import "core:strings"
import "vendor:android/java"
`

ANDROID_CODE :: `
State_% :: struct { view: ^java.View, activity: ^java.Activity, bar: ^java.ActionBar }

draw_% :: proc(state: ^State_%, names: []string) {
	java.ActionBar_addTab_ActionBar_Tab(state.bar, nil)
	assets, problem := java.Context_getAssets(state.activity)
	folder, _ := java.Context_getCacheDir(state.activity)
	fmt.println(assets, problem, folder, strings.join(names, ","), state.view.Drawable_Callback)
}
`

@(private = "file")
FILE_COUNT :: 12

@(private = "file")
PROCEDURES_PER_FILE :: 20

resolve_with_graphics :: proc(recorder: ^Recorder) {
	resolve_between_edits(recorder, GRAPHICS_IMPORTS, GRAPHICS_CODE)
}

resolve_with_darwin :: proc(recorder: ^Recorder) {
	resolve_between_edits(recorder, DARWIN_IMPORTS, DARWIN_CODE)
}

resolve_with_android :: proc(recorder: ^Recorder) {
	resolve_between_edits(recorder, ANDROID_IMPORTS, ANDROID_CODE, "linux_arm64")
}

@(private = "file")
fill_memory :: proc(resolve: proc(recorder: ^Recorder)) {
	recorder := Recorder {
		samples = make([]time.Duration, 200),
	}
	resolve(&recorder)
	assert(!recorder.is_failed)
}

@(private = "file")
write_app :: proc(directory, imports, code: string) {
	for file in 0 ..< FILE_COUNT {
		content := strings.builder_make(context.temp_allocator)
		strings.write_string(&content, imports)
		for procedure in 0 ..< PROCEDURES_PER_FILE {
			number := fmt.tprintf("%d_%d", file, procedure)
			numbered, _ := strings.replace_all(code, "%", number, context.temp_allocator)
			strings.write_string(&content, numbered)
		}
		testkit.write_file(directory, fmt.tprintf("app_%d.odin", file), strings.to_string(content))
	}
}

@(private = "file")
resolve_between_edits :: proc(recorder: ^Recorder, imports, code: string, target := "") {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	if target == "" {
		testkit.configure_odin_root(directory, ODIN_ROOT)
	} else {
		testkit.write_file(directory, workspace.CONFIG_NAME, fmt.tprintf(`{{"odin_root": %q, "target": %q}}`, ODIN_ROOT, target))
	}
	write_app(directory, imports, code)
	resolver := open_limited_resolver(directory)
	defer testkit.close_resolver(resolver)
	path := testkit.path_in(resolver.directory, "app_0.odin")
	text := strings.clone(snapshot.hold_file(&resolver.files, path).text)
	names := make([dynamic]sema.Name)
	unknown := 0
	for name in sema.names_in(&resolver.session, snapshot.hold_file(&resolver.files, path), context.temp_allocator) {
		if name.symbol != nil {
			append(&names, name)
		} else {
			unknown += 1
		}
	}
	fmt.assertf(len(names) > 500 && unknown <= PROCEDURES_PER_FILE, "%d names were found, %d are unknown", len(names), unknown)
	original := resolver.view
	for version := 0; next_sample(recorder); version += 1 {
		testkit.end_resolving(resolver)
		edited := text if version % 2 == 0 else strings.concatenate({text, "\n"}, context.temp_allocator)
		file := syntax.create(&resolver.documents, path, version, edited)
		_ = syntax.tree(file)
		resolver.view = snapshot.create({settings = original.settings, listings = original.listings, sources = original.sources, open_files = {file}})
		begin(recorder)
		testkit.begin_resolving(resolver)
		symbol := sema.symbol_at(&resolver.session, file, names[version * 7919 % len(names)].start)
		testkit.end_resolving(resolver)
		end(recorder)
		recorder.is_failed ||= symbol == nil
		snapshot.release(resolver.view)
		syntax.release(file)
		resolver.view = original
		testkit.begin_resolving(resolver)
		free_all(context.temp_allocator)
	}
}
