package files

import "../syntax"
import "../workspace"
import "core:slice"
import "core:strings"
import "core:sync"

File_Fact :: struct {
	path:         string,
	stamp:        workspace.Stamp,
	is_racy:      bool,
	is_unchanged: bool,
	is_changed:   bool,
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
	adopted: map[string]bool,
}

apply :: proc(root: ^Root, facts: []Fact, marks_scanned := false, allocator := context.allocator) -> (next: ^Root, changed: []string) {
	change := Change {
		root    = copy_root(root),
		changed = make([dynamic]string, allocator),
		adopted = make(map[string]bool, context.temp_allocator),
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
	forget_adopted(change.root, change.adopted)
	change.root.revision += 1
	change.root.disk_revision = change.root.revision
	return change.root, change.changed[:]
}

open_document :: proc(target: ^Root, file: ^syntax.File) -> ^Root {
	next := copy_root(target)
	root := target
	if file.content == 0 {
		file.content = next_content()
	}
	entry := new_entry(root.store, file.path, new_content(root.store, file.content))
	entry.open = syntax.retain(file)
	if known := entry_at(root, file.path); known != nil {
		entry.stamp = known.stamp
	}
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

@(private = "file")
entry_at :: proc(root: ^Root, path: string) -> ^Entry {
	found := listing(root, workspace.directory_of(path))
	if found == nil {
		return nil
	}
	index, is_found := find_entry(found.entries, path)
	return found.entries[index] if is_found else nil
}

@(private = "file")
copy_root :: proc(root: ^Root) -> ^Root {
	next := new(Root, root.store.allocator)
	next.revision, next.disk_revision = root.revision, root.disk_revision
	next.buckets = root.buckets
	next.is_scanned = root.is_scanned
	next.store = root.store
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
	sync.atomic_add(&root.late.reference_count, 1)
	next.late = root.late
	return next
}

@(private)
new_entry :: proc(store: ^Store, path: string, content: ^Content) -> ^Entry {
	entry := new(Entry, store.allocator)
	entry.content = content
	entry.path = strings.clone(path, store.allocator)
	entry.store = store
	entry.reference_count = 1
	return entry
}

@(private)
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
forget_late :: proc(root: ^Root, directory: string) {
	if !is_late(root.late, directory) {
		return
	}
	forgotten := make(map[string]bool, context.temp_allocator)
	forgotten[directory] = true
	forget_adopted(root, forgotten)
}

@(private = "file")
forget_adopted :: proc(root: ^Root, directories: map[string]bool) {
	if len(directories) == 0 {
		return
	}
	store := root.store
	old := root.late
	late := create_late(store)
	{
		sync.guard(&old.mutex)
		for key, found in old.listings {
			if key not_in directories {
				late.listings[found.directory] = retain_listing(found)
			}
		}
	}
	root.late = late
	release_late(store, old)
}

@(private)
is_late :: proc(late: ^Late, directory: string) -> bool {
	sync.guard(&late.mutex)
	return directory in late.listings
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
	forget_late(change.root, directory)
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
restamp :: proc(change: ^Change, index: int, stamp: workspace.Stamp) -> ^Entry {
	old := change.root.open[index]
	entry := new_entry(change.root.store, old.path, retain_content(old.content))
	entry.open = syntax.retain(old.open)
	entry.stamp = stamp
	change.root.open[index] = entry
	release_entry(old)
	return entry
}

@(private = "file")
was_read :: proc(found: ^Content) -> bool {
	_, has_hash := hash_of(found)
	return has_hash
}

@(private = "file")
adopt_listing :: proc(change: ^Change, fact: Fact) -> (is_changed: bool) {
	store := change.root.store
	old := listing(change.root, fact.directory)
	if old != nil {
		retain_listing(old)
	}
	defer if old != nil {
		release_listing(old)
	}
	entries := make([dynamic]^Entry, context.temp_allocator)
	is_first_adopted := old != nil && is_late(change.root.late, fact.directory) && change.root.is_scanned
	for found in fact.files {
		known: ^Entry
		if old != nil {
			if index, is_found := find_entry(old.entries, found.path); is_found {
				known = old.entries[index]
			}
		}
		if open_index, is_open := find_entry(change.root.open, found.path); is_open {
			opened := change.root.open[open_index]
			if opened.stamp != found.stamp {
				opened = restamp(change, open_index, found.stamp)
				is_changed = true
				append(&change.changed, strings.clone(found.path, change.changed.allocator))
			}
			append(&entries, retain_entry(opened))
			is_changed |= known == nil
			continue
		}
		is_same := known != nil && known.open == nil && known.stamp == found.stamp && !found.is_changed && (!known.is_racy || found.is_unchanged || !was_read(known.content))
		if is_same && is_first_adopted {
			append(&change.changed, strings.clone(found.path, change.changed.allocator))
		}
		if is_same && known.is_racy == found.is_racy {
			append(&entries, retain_entry(known))
			continue
		}
		entry := new_entry(store, found.path, retain_content(known.content) if is_same else new_content(store))
		entry.stamp = found.stamp
		entry.is_racy = found.is_racy
		append(&entries, entry)
		is_changed = true
		if !is_same {
			if old != nil || change.root.is_scanned {
				append(&change.changed, strings.clone(found.path, change.changed.allocator))
			}
		}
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
		if !slice.equal(old.folders, fact.folders) {
			remaining := make(map[string]bool, len(fact.folders), context.temp_allocator)
			for folder in fact.folders {
				remaining[folder] = true
			}
			for folder in old.folders {
				if folder not_in remaining && workspace.directory_of(folder) == fact.directory {
					is_changed |= remove_directory(change, folder)
				}
			}
		}
	}
	old_is_late := old != nil && is_late(change.root.late, fact.directory)
	if old_is_late {
		change.adopted[fact.directory] = true
	}
	is_same := old != nil && !old_is_late && old.is_listed && slice.equal(old.entries, entries[:]) && slice.equal(old.folders, fact.folders)
	if is_same {
		for entry in entries {
			release_entry(entry)
		}
		return
	}
	is_news := !old_is_late || is_first_adopted || !slice.equal(old.entries, entries[:])
	put_listing(change, new_listing(store, fact.directory, entries[:], fact.folders, true))
	return is_news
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
		if workspace.directory_of(folder) == directory {
			remove_directory(change, folder)
		}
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
		closed := new_entry(change.root.store, path, new_content(change.root.store))
		closed.is_racy = true
		inject_at(&entries, index, closed)
	}
	put_listing(change, new_listing(change.root.store, directory, entries[:], old.folders, old.is_listed))
}
