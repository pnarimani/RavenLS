package files

import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:slice"
import "core:strings"
import "core:sync"

Revision :: distinct u64
Content_Id :: syntax.Content_Id

BUCKETS :: 1024

@(private)
last_content: Content_Id

next_content :: proc() -> Content_Id {
	return sync.atomic_add(&last_content, 1) + 1
}

Content :: struct {
	id:              Content_Id,
	loaded:          ^syntax.File,
	hash:            u64,
	has_hash:        bool,
	memory:          int,
	older, newer:    ^Content,
	store:           ^Store,
	reference_count: int,
}

Entry :: struct {
	path:            string,
	content:         ^Content,
	stamp:           workspace.Stamp,
	is_racy:         bool,
	open:            ^syntax.File,
	store:           ^Store,
	reference_count: int,
}

Listing :: struct {
	directory:       string,
	entries:         []^Entry,
	folders:         []string,
	is_listed:       bool,
	allocator:       runtime.Allocator,
	reference_count: int,
}

@(private)
Late :: struct {
	mutex:           sync.Mutex,
	listings:        map[string]^Listing,
	reference_count: int,
}

@(private)
Bucket :: struct {
	listings:        []^Listing,
	reference_count: int,
}

Root :: struct {
	revision:        Revision,
	disk_revision:   Revision,
	buckets:         [BUCKETS]^Bucket,
	open:            []^Entry,
	late:            ^Late,
	is_scanned:      bool,
	store:           ^Store,
	reference_count: int,
}

create_root :: proc(store: ^Store, replaced: ^Root = nil) -> ^Root {
	root := new(Root, store.allocator)
	root.revision = replaced.revision + 1 if replaced != nil else 1
	root.disk_revision = root.revision
	root.store = store
	root.late = create_late(store)
	root.reference_count = 1
	return root
}

retain :: proc(root: ^Root) -> ^Root {
	sync.atomic_add(&root.reference_count, 1)
	return root
}

release :: proc(root: ^Root) {
	if sync.atomic_sub(&root.reference_count, 1) != 1 {
		return
	}
	for bucket in root.buckets {
		if bucket != nil {
			release_bucket(root.store, bucket)
		}
	}
	for entry in root.open {
		release_entry(entry)
	}
	release_late(root.store, root.late)
	delete(root.open, root.store.allocator)
	free(root, root.store.allocator)
}

listing :: proc(root: ^Root, directory: string) -> ^Listing {
	stored: ^Listing
	if bucket := root.buckets[bucket_of(directory)]; bucket != nil {
		if index, is_found := find_listing(bucket.listings, directory); is_found {
			stored = bucket.listings[index]
		}
	}
	if stored != nil && stored.is_listed {
		return stored
	}
	sync.guard(&root.late.mutex)
	late := root.late.listings[directory]
	return late if late != nil else stored
}

ensure_listing :: proc(root: ^Root, directory: string) -> ^Listing {
	known := listing(root, directory)
	if known != nil && known.is_listed {
		return known
	}
	trace.zone("files: list late", directory)
	walk: Walk
	init_walk(&walk, allocator = context.temp_allocator)
	list(&walk, directory)
	listed := walk.facts[0] if len(walk.facts) > 0 else Fact{}
	store := root.store
	entries := make([dynamic]^Entry, context.temp_allocator)
	for found in listed.files {
		if index, is_open := find_entry(root.open, found.path); is_open {
			append(&entries, retain_entry(root.open[index]))
			continue
		}
		added := new_entry(store, found.path, new_content(store))
		added.stamp = found.stamp
		added.is_racy = found.is_racy
		append(&entries, added)
	}
	for held in root.open {
		if workspace.directory_of(held.path) == directory {
			if index, is_found := find_entry(entries[:], held.path); !is_found {
				inject_at(&entries, index, retain_entry(held))
			}
		}
	}
	made := new_listing(store, directory, entries[:], listed.folders, true)
	if winner := keep_late(root.late, made); winner != made {
		release_listing(made)
		return winner
	}
	if root.is_scanned {
		report(store, directory)
	}
	return made
}

@(private = "file")
keep_late :: proc(late: ^Late, made: ^Listing) -> ^Listing {
	sync.guard(&late.mutex)
	if winner := late.listings[made.directory]; winner != nil {
		return winner
	}
	late.listings[made.directory] = made
	return made
}

@(private)
create_late :: proc(store: ^Store) -> ^Late {
	late := new(Late, store.allocator)
	late.listings = make(map[string]^Listing, store.allocator)
	late.reference_count = 1
	return late
}

@(private)
release_late :: proc(store: ^Store, late: ^Late) {
	if sync.atomic_sub(&late.reference_count, 1) != 1 {
		return
	}
	for _, found in late.listings {
		release_listing(found)
	}
	delete(late.listings)
	free(late, store.allocator)
}

entry :: proc(root: ^Root, path: string) -> ^Entry {
	if index, is_found := find_entry(root.open, path); is_found {
		return root.open[index]
	}
	directory := workspace.directory_of(path)
	if directory == "" {
		return nil
	}
	found := listing(root, directory)
	if found != nil {
		if index, is_found := find_entry(found.entries, path); is_found {
			return found.entries[index]
		}
		if found.is_listed {
			return nil
		}
	}
	found = ensure_listing(root, directory)
	index, is_found := find_entry(found.entries, path)
	return found.entries[index] if is_found else nil
}

open_file :: proc(root: ^Root, path: string) -> ^syntax.File {
	if index, is_found := find_entry(root.open, path); is_found {
		return root.open[index].open
	}
	return nil
}

package_files :: proc(root: ^Root, directory: string, target: workspace.Target, allocator := context.allocator) -> []string {
	if directory == "" {
		return nil
	}
	found := ensure_listing(root, directory)
	matching := make([dynamic]string, 0, len(found.entries), allocator)
	for candidate in found.entries {
		if workspace.is_package_file(name_of(candidate.path), target) {
			append(&matching, candidate.path)
		}
	}
	return matching[:]
}

open_files :: proc(root: ^Root, allocator := context.allocator) -> []^syntax.File {
	held := make([]^syntax.File, len(root.open), allocator)
	for found, i in root.open {
		held[i] = found.open
	}
	return held
}

content_of :: proc(root: ^Root, path: string) -> Content_Id {
	found := entry(root, path)
	return found.content.id if found != nil else 0
}

@(private)
name_of :: proc(path: string) -> string {
	return path[workspace.last_separator(path) + 1:]
}

@(private)
bucket_of :: proc(directory: string) -> int {
	return int(hash_bytes(transmute([]byte)directory) % BUCKETS)
}

@(private)
find_listing :: proc(listings: []^Listing, directory: string) -> (index: int, ok: bool) {
	return slice.binary_search_by(listings, directory, proc(found: ^Listing, directory: string) -> slice.Ordering {
		return slice.Ordering(strings.compare(found.directory, directory))
	})
}

@(private)
find_entry :: proc(entries: []^Entry, path: string) -> (index: int, ok: bool) {
	return slice.binary_search_by(entries, path, proc(found: ^Entry, path: string) -> slice.Ordering {
		return slice.Ordering(strings.compare(found.path, path))
	})
}

@(private)
retain_entry :: proc(entry: ^Entry) -> ^Entry {
	sync.atomic_add(&entry.reference_count, 1)
	return entry
}

@(private)
release_entry :: proc(entry: ^Entry) {
	if sync.atomic_sub(&entry.reference_count, 1) != 1 {
		return
	}
	store := entry.store
	release_content(entry.content)
	if entry.open != nil {
		syntax.release(entry.open)
	}
	delete(entry.path, store.allocator)
	free(entry, store.allocator)
}

@(private)
new_content :: proc(store: ^Store, id := Content_Id(0)) -> ^Content {
	content := new(Content, store.allocator)
	content.id = id if id != 0 else next_content()
	content.store = store
	content.reference_count = 1
	return content
}

@(private)
retain_content :: proc(content: ^Content) -> ^Content {
	sync.atomic_add(&content.reference_count, 1)
	return content
}

@(private)
release_content :: proc(content: ^Content) {
	if sync.atomic_sub(&content.reference_count, 1) != 1 {
		return
	}
	forget_loaded(content.store, content)
	free(content, content.store.allocator)
}

@(private)
retain_listing :: proc(found: ^Listing) -> ^Listing {
	sync.atomic_add(&found.reference_count, 1)
	return found
}

@(private)
release_listing :: proc(found: ^Listing) {
	if sync.atomic_sub(&found.reference_count, 1) != 1 {
		return
	}
	for item in found.entries {
		release_entry(item)
	}
	for folder in found.folders {
		delete(folder, found.allocator)
	}
	delete(found.entries, found.allocator)
	delete(found.folders, found.allocator)
	delete(found.directory, found.allocator)
	free(found, found.allocator)
}

@(private)
retain_bucket :: proc(bucket: ^Bucket) -> ^Bucket {
	sync.atomic_add(&bucket.reference_count, 1)
	return bucket
}

@(private)
release_bucket :: proc(store: ^Store, bucket: ^Bucket) {
	if sync.atomic_sub(&bucket.reference_count, 1) != 1 {
		return
	}
	for found in bucket.listings {
		release_listing(found)
	}
	delete(bucket.listings, store.allocator)
	free(bucket, store.allocator)
}
