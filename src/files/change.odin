package files

import "../syntax"
import "../workspace"
import "core:slice"
import "core:strings"

File_Fact :: struct {
	path:    string,
	stamp:   workspace.Stamp,
	is_racy: bool,
}

Fact :: struct {
	directory: string,
	exists:    bool,
	files:     []File_Fact,
	folders:   []string,
}

@(private = "file")
Change :: struct {
	root:    ^Root,
	copied:  [BUCKETS]bool,
	changed: [dynamic]string,
}

apply :: proc(root: ^Root, facts: []Fact, marks_scanned := false, allocator := context.allocator) -> (next: ^Root, changed: []string) {
	change := Change {
		root    = copy_root(root),
		changed = make([dynamic]string, allocator),
	}
	is_new_scan := marks_scanned && !root.is_scanned
	change.root.is_scanned ||= marks_scanned
	is_changed := is_new_scan
	for fact in facts {
		if fact.exists {
			is_changed |= adopt_listing(&change, fact)
		} else {
			is_changed |= remove_directory(&change, fact.directory)
		}
	}
	if !is_changed {
		release(change.root)
		return nil, change.changed[:]
	}
	change.root.revision += 1
	change.root.disk_revision = change.root.revision
	return change.root, change.changed[:]
}

open_document :: proc(root: ^Root, file: ^syntax.File) -> ^Root {
	next := copy_root(root)
	entry := new_entry(root.store, file.path)
	entry.open = syntax.retain(file)
	entry.content = next_content()
	open := slice.clone_to_dynamic(next.open, context.temp_allocator)
	index, is_found := find_entry(next.open, file.path)
	if is_found {
		release_entry(open[index])
		open[index] = entry
	} else {
		inject_at(&open, index, entry)
	}
	delete(next.open, root.store.allocator)
	next.open = slice.clone(open[:], root.store.allocator)
	change := Change{root = next, changed = make([dynamic]string, context.temp_allocator)}
	set_entry(&change, file.path, entry)
	next.revision += 1
	return next
}

close_document :: proc(root: ^Root, path: string) -> ^Root {
	index := find_entry(root.open, path) or_else -1
	next := copy_root(root)
	if index < 0 {
		return next
	}
	open := slice.clone_to_dynamic(next.open, context.temp_allocator)
	release_entry(open[index])
	ordered_remove(&open, index)
	delete(next.open, root.store.allocator)
	next.open = slice.clone(open[:], root.store.allocator)
	change := Change{root = next, changed = make([dynamic]string, context.temp_allocator)}
	drop_entry(&change, path)
	next.revision += 1
	next.disk_revision = next.revision
	return next
}

@(private)
fix_file :: proc(root: ^Root, file: ^syntax.File) -> ^Root {
	next := copy_root(root)
	entry := new_entry(root.store, file.path)
	entry.is_fixed = true
	entry.loaded = syntax.retain(file)
	entry.content = next_content()
	change := Change{root = next, changed = make([dynamic]string, context.temp_allocator)}
	set_entry(&change, file.path, entry)
	release_entry(entry)
	next.revision += 1
	return next
}

@(private = "file")
copy_root :: proc(root: ^Root) -> ^Root {
	next := new(Root, root.store.allocator)
	next^ = root^
	next.reference_count = 1
	for bucket in next.buckets {
		if bucket != nil {
			retain_bucket(bucket)
		}
	}
	next.open = slice.clone(root.open, root.store.allocator)
	for entry in next.open {
		retain_entry(entry)
	}
	return next
}

@(private)
new_entry :: proc(store: ^Store, path: string) -> ^Entry {
	entry := new(Entry, store.allocator)
	entry.path = strings.clone(path, store.allocator)
	entry.store = store
	entry.reference_count = 1
	return entry
}

@(private = "file")
new_listing :: proc(store: ^Store, directory: string, entries: []^Entry, folders: []string, is_listed: bool) -> ^Listing {
	listing := new(Listing, store.allocator)
	listing.directory = strings.clone(directory, store.allocator)
	listing.entries = slice.clone(entries, store.allocator)
	listing.folders = make([]string, len(folders), store.allocator)
	for folder, i in folders {
		listing.folders[i] = strings.clone(folder, store.allocator)
	}
	listing.is_listed = is_listed
	listing.allocator = store.allocator
	listing.reference_count = 1
	return listing
}

@(private = "file")
writable_bucket :: proc(change: ^Change, number: int) -> ^Bucket {
	store := change.root.store
	old := change.root.buckets[number]
	if change.copied[number] {
		return old
	}
	change.copied[number] = true
	bucket := new(Bucket, store.allocator)
	bucket.reference_count = 1
	if old != nil {
		bucket.listings = slice.clone(old.listings, store.allocator)
		for listing in bucket.listings {
			retain_listing(listing)
		}
		release_bucket(store, old)
	}
	change.root.buckets[number] = bucket
	return bucket
}

@(private = "file")
put_listing :: proc(change: ^Change, listing: ^Listing) {
	store := change.root.store
	bucket := writable_bucket(change, bucket_of(listing.directory))
	index, is_found := find_listing(bucket.listings, listing.directory)
	if is_found {
		release_listing(bucket.listings[index])
		bucket.listings[index] = listing
		return
	}
	listings := make([]^Listing, len(bucket.listings) + 1, store.allocator)
	copy(listings, bucket.listings[:index])
	listings[index] = listing
	copy(listings[index + 1:], bucket.listings[index:])
	delete(bucket.listings, store.allocator)
	bucket.listings = listings
}

@(private = "file")
take_listing :: proc(change: ^Change, directory: string) {
	store := change.root.store
	bucket := writable_bucket(change, bucket_of(directory))
	index, is_found := find_listing(bucket.listings, directory)
	if !is_found {
		return
	}
	release_listing(bucket.listings[index])
	listings := make([]^Listing, len(bucket.listings) - 1, store.allocator)
	copy(listings, bucket.listings[:index])
	copy(listings[index:], bucket.listings[index + 1:])
	delete(bucket.listings, store.allocator)
	bucket.listings = listings
}

@(private = "file")
adopt_listing :: proc(change: ^Change, fact: Fact) -> (is_changed: bool) {
	store := change.root.store
	old := listing(change.root, fact.directory)
	entries := make([dynamic]^Entry, context.temp_allocator)
	for found in fact.files {
		known: ^Entry
		if old != nil {
			if index, is_found := find_entry(old.entries, found.path); is_found {
				known = old.entries[index]
			}
		}
		if open_index, is_open := find_entry(change.root.open, found.path); is_open {
			append(&entries, retain_entry(change.root.open[open_index]))
			is_changed |= known == nil
			continue
		}
		if known != nil && known.open == nil && known.stamp == found.stamp && !known.is_racy {
			append(&entries, retain_entry(known))
			continue
		}
		entry := new_entry(store, found.path)
		entry.stamp = found.stamp
		entry.is_racy = found.is_racy
		entry.content = next_content()
		append(&entries, entry)
		is_changed = true
		append(&change.changed, strings.clone(found.path, change.changed.allocator))
	}
	slice.sort_by(entries[:], proc(a, b: ^Entry) -> bool {
		return a.path < b.path
	})
	for entry in change.root.open {
		if workspace.directory_of(entry.path) == fact.directory {
			if index, is_found := find_entry(entries[:], entry.path); !is_found {
				inject_at(&entries, index, retain_entry(entry))
			}
		}
	}
	if old != nil {
		for entry in old.entries {
			if _, is_kept := find_entry(entries[:], entry.path); !is_kept {
				is_changed = true
				append(&change.changed, strings.clone(entry.path, change.changed.allocator))
			}
		}
		for folder in old.folders {
			if !slice.contains(fact.folders, folder) {
				is_changed |= remove_directory(change, folder)
			}
		}
	}
	is_same := old != nil && old.is_listed && slice.equal(old.entries, entries[:]) && slice.equal(old.folders, fact.folders)
	if is_same {
		for entry in entries {
			release_entry(entry)
		}
		return
	}
	put_listing(change, new_listing(store, fact.directory, entries[:], fact.folders, true))
	return true
}

@(private = "file")
remove_directory :: proc(change: ^Change, directory: string) -> (is_changed: bool) {
	old := listing(change.root, directory)
	if old == nil {
		return false
	}
	retain_listing(old)
	defer release_listing(old)
	take_listing(change, directory)
	for folder in old.folders {
		remove_directory(change, folder)
	}
	kept := make([dynamic]^Entry, context.temp_allocator)
	for entry in old.entries {
		if entry.open != nil {
			append(&kept, retain_entry(entry))
		} else {
			append(&change.changed, strings.clone(entry.path, change.changed.allocator))
		}
	}
	if len(kept) > 0 {
		put_listing(change, new_listing(change.root.store, directory, kept[:], nil, false))
	}
	return true
}

@(private = "file")
set_entry :: proc(change: ^Change, path: string, entry: ^Entry) {
	directory := workspace.directory_of(path)
	old := listing(change.root, directory)
	entries := make([dynamic]^Entry, context.temp_allocator)
	if old != nil {
		for known in old.entries {
			if known.path != path {
				append(&entries, retain_entry(known))
			}
		}
	}
	index, _ := find_entry(entries[:], path)
	inject_at(&entries, index, retain_entry(entry))
	folders := old.folders if old != nil else nil
	put_listing(change, new_listing(change.root.store, directory, entries[:], folders, old != nil && old.is_listed))
}

@(private = "file")
drop_entry :: proc(change: ^Change, path: string) {
	directory := workspace.directory_of(path)
	old := listing(change.root, directory)
	if old == nil {
		return
	}
	index, is_found := find_entry(old.entries, path)
	if !is_found {
		return
	}
	entries := make([dynamic]^Entry, context.temp_allocator)
	for known, i in old.entries {
		if i != index {
			append(&entries, retain_entry(known))
		}
	}
	if old.is_listed {
		closed := new_entry(change.root.store, path)
		closed.is_racy = true
		closed.content = next_content()
		inject_at(&entries, index, closed)
	}
	put_listing(change, new_listing(change.root.store, directory, entries[:], old.folders, old.is_listed))
}
