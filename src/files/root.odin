package files

import "../syntax"
import "../workspace"
import "base:runtime"
import "core:hash/xxhash"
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

Entry :: struct {
	path:            string,
	content:         Content_Id,
	stamp:           workspace.Stamp,
	is_racy:         bool,
	is_fixed:        bool,
	open:            ^syntax.File,
	loaded:          ^syntax.File,
	hash:            u64,
	has_hash:        bool,
	memory:          int,
	older, newer:    ^Entry,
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
Bucket :: struct {
	listings:        []^Listing,
	reference_count: int,
}

Root :: struct {
	revision:        Revision,
	disk_revision:   Revision,
	buckets:         [BUCKETS]^Bucket,
	open:            []^Entry,
	is_scanned:      bool,
	store:           ^Store,
	reference_count: int,
}

create_root :: proc(store: ^Store) -> ^Root {
	root := new(Root, store.allocator)
	root.store = store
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
	delete(root.open, root.store.allocator)
	free(root, root.store.allocator)
}

listing :: proc(root: ^Root, directory: string) -> ^Listing {
	bucket := root.buckets[bucket_of(directory)]
	if bucket == nil {
		return nil
	}
	index, is_found := find_listing(bucket.listings, directory)
	return bucket.listings[index] if is_found else nil
}

entry :: proc(root: ^Root, path: string) -> ^Entry {
	if index, is_found := find_entry(root.open, path); is_found {
		return root.open[index]
	}
	found := listing(root, workspace.directory_of(path))
	if found == nil {
		return nil
	}
	index, is_found := find_entry(found.entries, path)
	return found.entries[index] if is_found else nil
}

open_file :: proc(root: ^Root, path: string) -> ^syntax.File {
	if index, is_found := find_entry(root.open, path); is_found {
		return root.open[index].open
	}
	return nil
}

package_files :: proc(root: ^Root, directory: string, target: workspace.Target, allocator := context.allocator) -> (entries: []^Entry, is_listed: bool) {
	found := listing(root, directory)
	if found == nil {
		return nil, false
	}
	matching := make([dynamic]^Entry, 0, len(found.entries), allocator)
	for candidate in found.entries {
		if workspace.is_package_file(name_of(candidate.path), target) {
			append(&matching, candidate)
		}
	}
	return matching[:], found.is_listed
}

@(private)
name_of :: proc(path: string) -> string {
	return path[workspace.last_separator(path) + 1:]
}

@(private)
bucket_of :: proc(directory: string) -> int {
	return int(u64(xxhash.XXH3_64(transmute([]byte)directory)) % BUCKETS)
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
	forget_loaded(store, entry)
	if entry.open != nil {
		syntax.release(entry.open)
	}
	delete(entry.path, store.allocator)
	free(entry, store.allocator)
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
