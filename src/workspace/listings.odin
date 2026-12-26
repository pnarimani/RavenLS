package workspace

import "../arenas"
import "../trace"
import "base:runtime"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

LISTINGS_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 256 << 10,
	keep_bytes = 256 << 10,
	max_free   = 2,
}

Listings :: struct {
	target:          Target,
	open_paths:      []string,
	lone_file:       Lone_File,
	mutex:           sync.Mutex,
	directories:     map[string]Listing,
	siblings:        [dynamic]^Listings,
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	reference_count: int,
}

Lone_File :: struct {
	directory: string,
	path:      string,
}

@(private)
Listing :: struct {
	stamp: Stamp,
	racy:  bool,
	files: []string,
}

create_listings :: proc(pool: ^arenas.Pool, target: Target, open_paths: []string, lone_file := Lone_File{}) -> ^Listings {
	trace.zone("workspace: create listings")
	arena := arenas.acquire(pool)
	context.allocator = virtual.arena_allocator(arena)
	listings := new(Listings)
	listings.target = target
	listings.open_paths = make([]string, len(open_paths))
	for path, i in open_paths {
		listings.open_paths[i] = strings.clone(path)
	}
	listings.lone_file = {strings.clone(lone_file.directory), strings.clone(lone_file.path)}
	listings.directories = make(map[string]Listing)
	listings.siblings = make([dynamic]^Listings)
	listings.arena = arena
	listings.pool = pool
	listings.reference_count = 1
	return listings
}

retain_listings :: proc(listings: ^Listings) -> ^Listings {
	sync.atomic_add(&listings.reference_count, 1)
	return listings
}

release_listings :: proc(listings: ^Listings) {
	if sync.atomic_sub(&listings.reference_count, 1) == 1 {
		for sibling in listings.siblings {
			release_listings(sibling)
		}
		arenas.release(listings.pool, listings.arena)
	}
}

listings_for :: proc(listings: ^Listings, target: Target) -> ^Listings {
	if listings.target == target {
		return listings
	}
	sync.guard(&listings.mutex)
	for sibling in listings.siblings {
		if sibling.target == target {
			return sibling
		}
	}
	sibling := create_listings(listings.pool, target, listings.open_paths)
	context.allocator = virtual.arena_allocator(listings.arena)
	append(&listings.siblings, sibling)
	return sibling
}

package_files :: proc(listings: ^Listings, directory: string) -> []string {
	if listings.lone_file.path != "" && listings.lone_file.directory == directory {
		return slice.from_ptr(&listings.lone_file.path, 1)
	}
	stamp, _ := stamp_of(directory)
	sync.guard(&listings.mutex)
	listing, is_known := listings.directories[directory]
	if is_known && listing.stamp == stamp && !listing.racy {
		return listing.files
	}

	trace.zone("workspace: list package files", directory)
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = context.temp_allocator
	read_at := read_clock()
	files := slice.to_dynamic(list_package_files(directory, listings.target))
	for path in listings.open_paths {
		if directory_of(path) == directory && is_package_file(os.base(path), listings.target) && !slice.contains(files[:], path) {
			append(&files, path)
		}
	}
	slice.sort(files[:])
	context.allocator = virtual.arena_allocator(listings.arena)
	kept := listing.files
	if !is_known || !slice.equal(kept, files[:]) {
		kept = make([]string, len(files))
		for path, i in files {
			kept[i] = strings.clone(path)
		}
	}
	key := directory if is_known else strings.clone(directory)
	listings.directories[key] = {stamp, is_racy(stamp, read_at), kept}
	return kept
}
