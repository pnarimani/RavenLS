package indexing

import "../../index"
import "../../machine"
import "../../service"
import "../../snapshot"
import "../../syntax"
import "../../workspace"
import "core:os"

@(private = "file")
MAX_OTHER_PLATFORMS :: 2

@(private)
Platform :: struct {
	settings: ^workspace.Settings,
	build:    ^Build,
	current:  ^index.Snapshot,
	used:     int,
}

@(private)
platform_wanted :: proc(data: rawptr, owner: ^service.Owner, configuration: int) {
	indexing := (^Indexing)(data)
	if indexing.settings == nil || configuration < 0 || configuration >= len(indexing.settings.configurations) {
		return
	}
	if want_platform(indexing, workspace.settings_of_configuration(indexing.settings, configuration)) {
		start_platform_builds(indexing, owner)
		publish_platforms(indexing, owner)
	}
}

@(private)
want_platforms_of_project :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	for i in 0 ..< indexing.settings.project_count {
		want_platform(indexing, workspace.settings_of_configuration(indexing.settings, i))
	}
	for file in service.current_view(owner).open_files {
		want_platform_of_file(indexing, file)
	}
	publish_platforms(indexing, owner)
}

@(private)
want_platform_of_file :: proc(indexing: ^Indexing, file: ^syntax.File) -> (is_new: bool) {
	if indexing.settings == nil || !os.is_absolute_path(file.path) {
		return false
	}
	name := os.base(file.path)
	tags := syntax.header_tags(file.text, context.temp_allocator)
	if workspace.belongs_to_target(name, tags, indexing.settings.target) {
		return false
	}
	configuration := workspace.configuration_for(indexing.settings, name, tags) or_return
	return want_platform(indexing, workspace.settings_of_configuration(indexing.settings, configuration))
}

@(private)
start_platform_builds :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	if indexing.build != nil {
		return
	}
	for &platform in indexing.platforms {
		if platform.build != nil || platform.current != nil {
			continue
		}
		platform.build = start_build(indexing, platform.settings)
		for file in service.current_view(owner).open_files {
			remember(indexing, file.path, file)
		}
	}
}

@(private)
give_up_platforms_when_critical :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	if len(indexing.platforms) > 0 && is_memory_critical(indexing) {
		forget_platforms(indexing)
		publish_platforms(indexing, owner)
	}
}

@(private = "file")
is_memory_critical :: proc(indexing: ^Indexing) -> bool {
	return machine.limits_now(indexing.host.machine).pressure == .Critical
}

@(private)
is_building_platform :: proc(indexing: ^Indexing) -> bool {
	for platform in indexing.platforms {
		if platform.build != nil {
			return true
		}
	}
	return false
}

@(private)
platform_of :: proc(indexing: ^Indexing, build: ^Build) -> (found: ^Platform, is_platform: bool) {
	for &platform in indexing.platforms {
		if platform.build == build {
			return &platform, true
		}
	}
	return nil, false
}

@(private)
finish_platform :: proc(indexing: ^Indexing, owner: ^service.Owner, platform: ^Platform, built: ^index.Snapshot) {
	release_build(platform.build)
	platform.build = nil
	platform.current = built
	publish_platforms(indexing, owner)
	start_update(indexing, owner)
}

@(private)
forget_platforms :: proc(indexing: ^Indexing) {
	for &platform in indexing.platforms {
		forget_platform(&platform)
	}
	clear(&indexing.platforms)
}

@(private)
publish_platforms :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	ready := make([dynamic]snapshot.Platform, 0, len(indexing.platforms), context.temp_allocator)
	pending := 0
	for platform in indexing.platforms {
		target := platform.settings.target
		target.subtarget = workspace.subtarget_of(&platform.settings.configuration)
		append(&ready, snapshot.Platform{target, platform.current})
		pending += int(platform.current == nil)
	}
	service.publish_platforms(owner, ready[:], pending)
}

@(private = "file")
want_platform :: proc(indexing: ^Indexing, settings: ^workspace.Settings) -> (is_new: bool) {
	if workspace.is_same_platform(&settings.configuration, &indexing.settings.configuration) || is_memory_critical(indexing) {
		return false
	}
	indexing.uses += 1
	for &platform in indexing.platforms {
		if workspace.is_same_platform(&platform.settings.configuration, &settings.configuration) {
			platform.used = indexing.uses
			return false
		}
	}
	make_room(indexing)
	append(&indexing.platforms, Platform{settings = workspace.retain_settings(settings), used = indexing.uses})
	return true
}

@(private = "file")
make_room :: proc(indexing: ^Indexing) {
	pressure := machine.limits_now(indexing.host.machine).pressure
	allowed := MAX_OTHER_PLATFORMS if pressure == .Unknown || pressure == .Plenty else 1
	for {
		others, oldest := 0, -1
		for platform, i in indexing.platforms {
			if is_of_project(indexing, platform) {
				continue
			}
			others += 1
			if oldest < 0 || platform.used < indexing.platforms[oldest].used {
				oldest = i
			}
		}
		if others < allowed || oldest < 0 {
			return
		}
		forget_platform(&indexing.platforms[oldest])
		ordered_remove(&indexing.platforms, oldest)
	}
}

@(private = "file")
is_of_project :: proc(indexing: ^Indexing, platform: Platform) -> bool {
	for i in 0 ..< indexing.settings.project_count {
		candidate := workspace.settings_of_configuration(indexing.settings, i)
		if workspace.is_same_platform(&candidate.configuration, &platform.settings.configuration) {
			return true
		}
	}
	return false
}

@(private = "file")
forget_platform :: proc(platform: ^Platform) {
	if platform.build != nil {
		cancel_build(platform.build)
		release_build(platform.build)
	}
	if platform.current != nil {
		index.release(platform.current)
	}
	workspace.release_settings(platform.settings)
}
