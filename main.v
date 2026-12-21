// Mini Notes: Vulpi application serving the Svelte frontend and storing
// notes natively through the storage plugin.
//
// Build the frontend first (`npm run build` in frontend/): its output is
// embedded into the binary with $embed_file.
module main

import json2
import os
import time
import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.osinfo
import vulpi.plugins.storage
import vulpi.runtime

const app_id = 'dev.vulpi.mobilapp'
const window_name = 'main'
const app_origin = 'vulpi://app'

const command_notes_list = 'notes.list'
const command_notes_add = 'notes.add'
const command_notes_delete = 'notes.delete'
const command_notes_update = 'notes.update'
const command_notes_restore = 'notes.restore'
const command_notes_pin = 'notes.pin'
const command_notes_export = 'notes.export'

const notes_commands = [command_notes_list, command_notes_add, command_notes_delete,
	command_notes_update, command_notes_restore, command_notes_pin, command_notes_export]

// event_notes_changed is pushed from V to every window after a change.
const event_notes_changed = 'notes.changed'

// notes_key is the storage key holding the whole notes list as JSON.
const notes_key = 'notes'

// data_file_mode keeps saved files readable by the current user only.
const data_file_mode = u32(0o600)

const max_title_len = 80
const max_content_len = 10000
const max_tags = 10
const max_tag_len = 30

// Note is one note, as exchanged with the frontend.
pub struct Note {
pub:
	id         i64
	title      string
	content    string
	created_at i64  // Unix time in milliseconds
	updated_at i64  // Unix time in milliseconds; 0 if never edited
	pinned     bool // shown above the other notes
	tags       []string
}

// NoteInput is the payload of `notes.add`.
struct NoteInput {
	title   string
	content string
	tags    []string
}

// NotePin is the payload of `notes.pin`.
struct NotePin {
	id     i64
	pinned bool
}

// NoteUpdate is the payload of `notes.update`.
struct NoteUpdate {
	id      i64
	title   string
	content string
	tags    []string
}

// NotesStore keeps notes in memory, newest first, and persists the full
// list under one storage key on every change.
@[heap]
pub struct NotesStore {
mut:
	notes   []Note
	backing storage.Store
}

// new_notes_store opens the store under `data_dir` and loads saved notes.
pub fn new_notes_store(data_dir string) !&NotesStore {
	backing := storage.new_store(data_dir)!
	mut store := &NotesStore{
		backing: backing
	}
	if backing.has(notes_key) {
		raw := backing.get(notes_key)!
		store.notes = json2.decode[[]Note](raw) or {
			return error('mobilapp: corrupt notes data: ${err.msg()}')
		}
	}
	return store
}

// write_json_atomic replaces the value of `key` atomically: the data goes
// to a temporary file that is fsynced and then renamed over <key>.json, so
// a crash mid-write leaves either the old or the new value, never a
// truncated file. The on-disk format is the one `storage.set` writes, so
// `storage.get` (and older app versions) still read it.
fn write_json_atomic(mut store storage.Store, key string, json string) ! {
	name := storage.file_name(key)!
	data := storage.encode_json_string(json)
	store.scoped.write_bytes_atomic(name, data.bytes(), data_file_mode)!
}

fn (mut s NotesStore) persist() ! {
	write_json_atomic(mut s.backing, notes_key, json2.encode(s.notes))!
}

// list returns all notes as a JSON array, newest first.
pub fn (s &NotesStore) list() string {
	return json2.encode(s.notes)
}

// clean_fields trims a note's title and content and checks their length.
fn clean_fields(title string, content string) !(string, string) {
	t := title.trim_space()
	c := content.trim_space()
	if t == '' || c == '' {
		return error('mobilapp: title and content must not be empty')
	}
	if t.runes().len > max_title_len {
		return error('mobilapp: title is longer than ${max_title_len} characters')
	}
	if c.runes().len > max_content_len {
		return error('mobilapp: content is longer than ${max_content_len} characters')
	}
	return t, c
}

// clean_tags trims tags (and a leading '#'), collapses inner spaces, drops
// empty ones and case-insensitive duplicates, and checks their count and
// length. The first spelling of a tag is kept.
fn clean_tags(raw []string) ![]string {
	mut tags := []string{}
	mut seen := map[string]bool{}
	for r in raw {
		tag := r.trim_space().trim_left('#').fields().join(' ')
		if tag == '' {
			continue
		}
		if tag.contains(',') {
			return error('mobilapp: a tag must not contain a comma')
		}
		if tag.runes().len > max_tag_len {
			return error('mobilapp: tag "${tag}" is longer than ${max_tag_len} characters')
		}
		key := tag.to_lower()
		if key in seen {
			continue
		}
		seen[key] = true
		tags << tag
	}
	if tags.len > max_tags {
		return error('mobilapp: a note has at most ${max_tags} tags')
	}
	return tags
}

// add validates and saves a note, and returns it as JSON.
pub fn (mut s NotesStore) add(title string, content string, tags ...string) !string {
	t, c := clean_fields(title, content)!
	clean := clean_tags(tags)!
	mut id := time.now().unix_milli()
	// Keep ids unique even when two notes are added in the same millisecond.
	if s.notes.len > 0 && id <= s.notes[0].id {
		id = s.notes[0].id + 1
	}
	note := Note{
		id:         id
		title:      t
		content:    c
		created_at: time.now().unix_milli()
		tags:       clean
	}
	s.notes.prepend(note)
	s.persist() or {
		s.notes.delete(0)
		return err
	}
	return json2.encode(note)
}

// delete removes the note with `id`; it returns an error if none exists.
pub fn (mut s NotesStore) delete(id i64) ! {
	idx := s.notes.index_by_id(id) or { return error('mobilapp: no note with id ${id}') }
	removed := s.notes[idx]
	s.notes.delete(idx)
	s.persist() or {
		s.notes.insert(idx, removed)
		return err
	}
}

// update replaces the title, content and tags of the note with `id`, keeps
// its place in the list, and returns the edited note as JSON.
pub fn (mut s NotesStore) update(id i64, title string, content string, tags ...string) !string {
	idx := s.notes.index_by_id(id) or { return error('mobilapp: no note with id ${id}') }
	t, c := clean_fields(title, content)!
	clean := clean_tags(tags)!
	old := s.notes[idx]
	edited := Note{
		...old
		title:      t
		content:    c
		tags:       clean
		updated_at: time.now().unix_milli()
	}
	s.notes[idx] = edited
	s.persist() or {
		s.notes[idx] = old
		return err
	}
	return json2.encode(edited)
}

// set_pinned pins or unpins the note with `id` and returns it as JSON.
// Pinning is not an edit: updated_at and the stored order are unchanged
// (the frontend shows pinned notes first).
pub fn (mut s NotesStore) set_pinned(id i64, pinned bool) !string {
	idx := s.notes.index_by_id(id) or { return error('mobilapp: no note with id ${id}') }
	old := s.notes[idx]
	if old.pinned == pinned {
		return json2.encode(old)
	}
	s.notes[idx] = Note{
		...old
		pinned: pinned
	}
	s.persist() or {
		s.notes[idx] = old
		return err
	}
	return json2.encode(s.notes[idx])
}

// restore puts back a deleted note with its original id and dates (to undo
// a deletion), at its place in the newest-first order, and returns it as
// JSON. It refuses a note whose id is already used.
pub fn (mut s NotesStore) restore(note Note) !string {
	if note.id <= 0 || note.created_at <= 0 || note.updated_at < 0 {
		return error('mobilapp: invalid note to restore')
	}
	if _ := s.notes.index_by_id(note.id) {
		return error('mobilapp: a note with id ${note.id} already exists')
	}
	t, c := clean_fields(note.title, note.content)!
	restored := Note{
		...note
		title:   t
		content: c
		tags:    clean_tags(note.tags)!
	}
	mut idx := 0
	for idx < s.notes.len && s.notes[idx].id > restored.id {
		idx++
	}
	s.notes.insert(idx, restored)
	s.persist() or {
		s.notes.delete(idx)
		return err
	}
	return json2.encode(restored)
}

fn (notes []Note) index_by_id(id i64) ?int {
	for i, n in notes {
		if n.id == id {
			return i
		}
	}
	return none
}

// handle_add decodes a `notes.add` payload: {"title": "...", "content": "..."}.
fn handle_add(mut store NotesStore, payload string) !string {
	input := json2.decode[NoteInput](payload) or {
		return error('mobilapp: invalid notes.add payload')
	}
	return store.add(input.title, input.content, ...input.tags)!
}

// handle_update decodes a `notes.update` payload:
// {"id": 1, "title": "...", "content": "..."}.
fn handle_update(mut store NotesStore, payload string) !string {
	input := json2.decode[NoteUpdate](payload) or {
		return error('mobilapp: invalid notes.update payload')
	}
	return store.update(input.id, input.title, input.content, ...input.tags)!
}

// handle_restore decodes a `notes.restore` payload: a whole note, as
// `notes.list` returned it.
fn handle_restore(mut store NotesStore, payload string) !string {
	note := json2.decode[Note](payload) or {
		return error('mobilapp: invalid notes.restore payload')
	}
	return store.restore(note)!
}

// handle_pin decodes a `notes.pin` payload: {"id": 1, "pinned": true}.
fn handle_pin(mut store NotesStore, payload string) !string {
	input := json2.decode[NotePin](payload) or {
		return error('mobilapp: invalid notes.pin payload')
	}
	return store.set_pinned(input.id, input.pinned)!
}

// parse_note_id decodes a `notes.delete` payload: the note id.
fn parse_note_id(payload string) !i64 {
	raw := payload.trim_space().trim('"')
	id := raw.i64()
	if raw == '' || '${id}' != raw {
		return error('mobilapp: invalid note id "${payload}"')
	}
	return id
}

// NotesChanged is the payload of the `notes.changed` event.
struct NotesChanged {
	action string // "added", "updated", "deleted", "restored", "pinned" or "unpinned"
	id     i64
	count  int // number of notes after the change
}

// notes_changed_payload builds the JSON payload of `notes.changed`.
fn notes_changed_payload(action string, id i64, count int) string {
	return json2.encode(NotesChanged{
		action: action
		id:     id
		count:  count
	})
}

// data_dir returns the per-user directory for one kind of application data
// ('notes', 'rates').
fn data_dir(kind string) string {
	base := osinfo.standard_dirs().data_dir
	root := if base != '' { base } else { os.temp_dir() }
	return os.join_path(root, 'mobilapp', kind)
}

// app_permissions grants exactly the app's own commands to its window.
fn app_permissions() capabilities.PermissionSet {
	mut perms := capabilities.new_permission_set()
	mut commands := notes_commands.clone()
	commands << rates_commands
	for cmd in commands {
		perms.grant(capabilities.Capability{
			window:  window_name
			command: cmd
			scopes:  [app_origin]
		})
	}
	return perms
}

// frontend_assets embeds the Vite build output (frontend/dist).
fn frontend_assets() map[string][]u8 {
	return {
		'index.html':                               $embed_file('frontend/dist/index.html').to_bytes()
		'assets/app.js':                            $embed_file('frontend/dist/assets/app.js').to_bytes()
		'assets/style.css':                         $embed_file('frontend/dist/assets/style.css').to_bytes()
		'favicon.svg':                              $embed_file('frontend/dist/favicon.svg').to_bytes()
		// Inter font, Latin subsets (see frontend/src/app.css).
		'assets/inter-latin-wght-normal.woff2':     $embed_file('frontend/dist/assets/inter-latin-wght-normal.woff2').to_bytes()
		'assets/inter-latin-ext-wght-normal.woff2': $embed_file('frontend/dist/assets/inter-latin-ext-wght-normal.woff2').to_bytes()
	}
}

fn main() {
	dir := data_dir('notes')
	rates_dir := data_dir('rates')
	for d in [dir, rates_dir] {
		os.mkdir_all(d) or { panic('mobilapp: cannot create ${d}: ${err}') }
	}
	mut store := new_notes_store(dir) or { panic(err) }
	mut rates := new_rates_store(rates_dir, download_rates) or { panic(err) }

	mut wb := runtime.new_webview_backend(runtime.WebviewBackendConfig{
		window_name: window_name
		url:         '${app_origin}/index.html'
		origin:      app_origin
		app_id:      app_id
		app_name:    'Mini Notes'
		perms:       app_permissions()
		assets:      frontend_assets()
	}) or { panic(err) }

	wb.register_command(command_notes_list, fn [store] (_msg ipc.Message) !string {
		return store.list()
	})
	wb.register_command(command_notes_add, fn [mut store, mut wb] (msg ipc.Message) !string {
		result := handle_add(mut store, msg.payload)!
		note := json2.decode[Note](result)!
		// V -> JS: tell every window that the list changed. A failed emit
		// must not fail the command, which already succeeded.
		wb.emit_all(event_notes_changed, notes_changed_payload('added', note.id, store.notes.len)) or {
			eprintln('mobilapp: emit ${event_notes_changed}: ${err}')
		}
		return result
	})
	wb.register_command(command_notes_update, fn [mut store, mut wb] (msg ipc.Message) !string {
		result := handle_update(mut store, msg.payload)!
		note := json2.decode[Note](result)!
		wb.emit_all(event_notes_changed, notes_changed_payload('updated', note.id, store.notes.len)) or {
			eprintln('mobilapp: emit ${event_notes_changed}: ${err}')
		}
		return result
	})
	wb.register_command(command_notes_restore, fn [mut store, mut wb] (msg ipc.Message) !string {
		result := handle_restore(mut store, msg.payload)!
		note := json2.decode[Note](result)!
		wb.emit_all(event_notes_changed, notes_changed_payload('restored', note.id, store.notes.len)) or {
			eprintln('mobilapp: emit ${event_notes_changed}: ${err}')
		}
		return result
	})
	wb.register_command(command_notes_pin, fn [mut store, mut wb] (msg ipc.Message) !string {
		result := handle_pin(mut store, msg.payload)!
		note := json2.decode[Note](result)!
		action := if note.pinned { 'pinned' } else { 'unpinned' }
		wb.emit_all(event_notes_changed, notes_changed_payload(action, note.id, store.notes.len)) or {
			eprintln('mobilapp: emit ${event_notes_changed}: ${err}')
		}
		return result
	})
	wb.register_command(command_notes_export, fn [store] (msg ipc.Message) !string {
		return handle_export(store, msg.payload)!
	})
	wb.register_command(command_notes_delete, fn [mut store, mut wb] (msg ipc.Message) !string {
		id := parse_note_id(msg.payload)!
		store.delete(id)!
		wb.emit_all(event_notes_changed, notes_changed_payload('deleted', id, store.notes.len)) or {
			eprintln('mobilapp: emit ${event_notes_changed}: ${err}')
		}
		return 'ok'
	})

	wb.register_command(command_rates_get, fn [mut rates] (_msg ipc.Message) !string {
		return rates.get()
	})
	wb.register_command(command_rates_refresh, fn [mut rates, mut wb] (_msg ipc.Message) !string {
		if !rates.begin_refresh() {
			return 'running' // its event will come
		}
		// In a thread: the download may take seconds and commands run on
		// the WebView's bridge thread, which would freeze the page.
		spawn refresh_and_notify(mut rates, fn [mut wb] (payload string) {
			wb.emit_all(event_rates_changed, payload) or {
				eprintln('mobilapp: emit ${event_rates_changed}: ${err}')
			}
		})
		return 'started'
	})
	wb.register_command(command_rates_open_source, fn (_msg ipc.Message) !string {
		open_rates_source()!
		return 'ok'
	})

	_ = wb.create_window('Mini Notes', 420, 840) or { panic(err) }
	wb.run() or { panic(err) }
}
