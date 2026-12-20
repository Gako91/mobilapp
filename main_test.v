module main

import json2
import os
import time
import vulpi.plugins.storage

fn temp_dir(name string) string {
	dir := os.join_path(os.temp_dir(), 'mobilapp_test_${name}_${os.getpid()}')
	os.rmdir_all(dir) or {}
	return dir
}

fn test_add_list_and_persist() {
	dir := temp_dir('persist')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	assert store.list() == '[]'
	store.add('Premier', 'Contenu 1')!
	store.add('  Deuxième  ', 'Contenu 2')!
	reopened := new_notes_store(dir)!
	notes := json2.decode[[]Note](reopened.list())!
	assert notes.len == 2
	assert notes[0].title == 'Deuxième' // newest first, trimmed
	assert notes[1].title == 'Premier'
	assert notes[0].id != notes[1].id
}

fn test_add_rejects_empty_and_too_long() {
	dir := temp_dir('invalid')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	if _ := store.add('   ', 'x') {
		assert false, 'empty title accepted'
	}
	if _ := store.add('x'.repeat(max_title_len + 1), 'x') {
		assert false, 'long title accepted'
	}
	assert store.list() == '[]'
}

fn test_delete() {
	dir := temp_dir('delete')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	created := json2.decode[Note](store.add('A', 'a')!)!
	assert parse_note_id('"${created.id}"')! == created.id
	store.delete(parse_note_id('${created.id}')!)!
	assert new_notes_store(dir)!.list() == '[]'
	if _ := store.delete(created.id) {
		assert false, 'deleting a missing note succeeded'
	}
	if _ := parse_note_id('abc') {
		assert false, 'invalid id accepted'
	}
}

fn test_handle_add_payload() {
	dir := temp_dir('payload')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	out := handle_add(mut store, '{"title":"T","content":"C"}')!
	note := json2.decode[Note](out)!
	assert note.title == 'T' && note.content == 'C'
	if _ := handle_add(mut store, 'not json') {
		assert false, 'invalid payload accepted'
	}
}

fn test_permissions_only_grant_notes_commands() {
	perms := app_permissions()
	assert perms.check(command_notes_add, window_name, app_origin)
	assert !perms.check('fs.read', window_name, app_origin)
	assert !perms.check(command_notes_add, window_name, 'https://evil.example')
}

fn test_notes_changed_payload() {
	assert notes_changed_payload('added', 42, 3) == '{"action":"added","id":42,"count":3}'
}

fn test_persist_is_atomic_and_keeps_storage_format() {
	dir := temp_dir('atomic')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	store.add('Un', 'a')!
	store.add('Deux', 'b')! // second write replaces an existing file
	// Same format as storage.set: storage.get decodes it.
	saved := storage.new_store(dir)!.get(notes_key)!
	assert json2.decode[[]Note](saved)!.len == 2
	// Only notes.json is left: no temporary file behind.
	assert os.ls(dir)! == ['notes.json']
	$if !windows {
		assert os.inode(os.join_path(dir, 'notes.json')).bitmask() & 0o777 == 0o600
	}
}

fn test_reads_notes_written_by_storage_set() {
	dir := temp_dir('compat')
	defer { os.rmdir_all(dir) or {} }
	// Notes saved by earlier app versions, through storage.set.
	old := json2.encode([Note{
		id:         1
		title:      'Ancienne'
		content:    'x'
		created_at: 1
	}])
	storage.new_store(dir)!.set(notes_key, old)!
	mut store := new_notes_store(dir)!
	store.add('Nouvelle', 'y')!
	notes := json2.decode[[]Note](new_notes_store(dir)!.list())!
	assert notes.map(it.title) == ['Nouvelle', 'Ancienne']
}

fn test_update_keeps_place_and_dates() {
	dir := temp_dir('update')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	first := json2.decode[Note](store.add('Un', 'a')!)!
	store.add('Deux', 'b')!
	assert first.updated_at == 0
	edited := json2.decode[Note](handle_update(mut store,
		'{"id":${first.id},"title":"  Un bis ","content":"a modifié"}')!)!
	assert edited.id == first.id && edited.created_at == first.created_at
	assert edited.title == 'Un bis' && edited.content == 'a modifié'
	assert edited.updated_at >= first.created_at
	notes := json2.decode[[]Note](new_notes_store(dir)!.list())!
	assert notes.map(it.title) == ['Deux', 'Un bis'] // place kept, persisted
}

fn test_update_rejects_invalid_input_and_keeps_note() {
	dir := temp_dir('update_invalid')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	note := json2.decode[Note](store.add('Un', 'a')!)!
	if _ := store.update(note.id, ' ', 'x') {
		assert false, 'empty title accepted'
	}
	if _ := store.update(note.id + 1, 'T', 'x') {
		assert false, 'missing note updated'
	}
	if _ := handle_update(mut store, 'nope') {
		assert false, 'invalid payload accepted'
	}
	assert json2.decode[[]Note](store.list())![0] == note
}

fn test_restore_undoes_delete_in_place() {
	dir := temp_dir('restore')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	for t in ['Un', 'Deux', 'Trois'] {
		store.add(t, 'x')!
	}
	middle := json2.decode[[]Note](store.list())![1]
	store.delete(middle.id)!
	restored := json2.decode[Note](handle_restore(mut store, json2.encode(middle))!)!
	assert restored == middle // same id and dates
	notes := json2.decode[[]Note](new_notes_store(dir)!.list())!
	assert notes.map(it.title) == ['Trois', 'Deux', 'Un']
	// Restoring twice would duplicate the id.
	if _ := store.restore(middle) {
		assert false, 'duplicate id restored'
	}
	if _ := handle_restore(mut store, '{"id":0,"title":"T","content":"c","created_at":1}') {
		assert false, 'invalid note restored'
	}
}

fn test_reads_notes_saved_without_updated_at_or_pinned() {
	dir := temp_dir('no_updated_at')
	defer { os.rmdir_all(dir) or {} }
	storage.new_store(dir)!.set(notes_key, '[{"id":1,"title":"T","content":"c","created_at":1}]')!
	notes := json2.decode[[]Note](new_notes_store(dir)!.list())!
	assert notes.len == 1 && notes[0].updated_at == 0 && !notes[0].pinned
}

fn test_permissions_grant_every_notes_command() {
	perms := app_permissions()
	for cmd in notes_commands {
		assert perms.check(cmd, window_name, app_origin)
	}
}

// Every file the built frontend loads must be embedded, or the WebView
// gets a 404 for it (a missing font would silently fall back).
fn test_frontend_assets_cover_every_reference() {
	assets := frontend_assets()
	dist := os.join_path(os.dir(@FILE), 'frontend', 'dist')
	html := os.read_file(os.join_path(dist, 'index.html'))!
	css := os.read_file(os.join_path(dist, 'assets', 'style.css'))!
	mut refs := []string{}
	for attr in ['src="', 'href="'] {
		for part in html.split(attr)[1..] {
			refs << part.all_before('"')
		}
	}
	for part in css.split('url(')[1..] {
		refs << part.all_before(')').trim('\'"')
	}
	assert refs.any(it.ends_with('.woff2'))
	for r in refs {
		if r.contains('://') || r.starts_with('data:') {
			continue
		}
		assert r.trim_left('./') in assets, 'not embedded: ${r}'
	}
}

fn test_pin_and_unpin() {
	dir := temp_dir('pin')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	first := json2.decode[Note](store.add('Un', 'a')!)!
	store.add('Deux', 'b')!
	assert !first.pinned
	pinned := json2.decode[Note](handle_pin(mut store, '{"id":${first.id},"pinned":true}')!)!
	assert pinned.pinned && pinned.updated_at == 0 // pinning is not an edit
	notes := json2.decode[[]Note](new_notes_store(dir)!.list())!
	assert notes.map(it.title) == ['Deux', 'Un'] // stored order unchanged
	assert notes[1].pinned // persisted
	// Pinning twice is a no-op; unpinning works.
	assert json2.decode[Note](store.set_pinned(first.id, true)!)!.pinned
	assert !json2.decode[Note](store.set_pinned(first.id, false)!)!.pinned
	assert !json2.decode[[]Note](new_notes_store(dir)!.list())![1].pinned
}

fn test_pin_rejects_invalid_input() {
	dir := temp_dir('pin_invalid')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	note := json2.decode[Note](store.add('Un', 'a')!)!
	if _ := store.set_pinned(note.id + 1, true) {
		assert false, 'missing note pinned'
	}
	if _ := handle_pin(mut store, 'nope') {
		assert false, 'invalid payload accepted'
	}
}

fn test_restore_keeps_pinned() {
	dir := temp_dir('restore_pinned')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	note := json2.decode[Note](store.add('Un', 'a')!)!
	pinned := json2.decode[Note](store.set_pinned(note.id, true)!)!
	store.delete(note.id)!
	assert json2.decode[Note](store.restore(pinned)!)!.pinned
}

fn test_tags_are_cleaned_on_add_update_and_restore() {
	dir := temp_dir('tags')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	added := json2.decode[Note](handle_add(mut store,
		'{"title":"T","content":"c","tags":["  Travail ","#idées","travail","","Mes   projets"]}')!)!
	assert added.tags == ['Travail', 'idées', 'Mes projets']
	edited := json2.decode[Note](handle_update(mut store,
		'{"id":${added.id},"title":"T","content":"c","tags":["perso"]}')!)!
	assert edited.tags == ['perso']
	assert json2.decode[[]Note](new_notes_store(dir)!.list())![0].tags == ['perso']
	// Without tags in the payload, a note has none.
	plain := json2.decode[Note](handle_add(mut store, '{"title":"U","content":"d"}')!)!
	assert plain.tags == []
	store.delete(edited.id)!
	assert json2.decode[Note](store.restore(edited)!)!.tags == ['perso']
}

fn test_tags_are_validated() {
	dir := temp_dir('tags_invalid')
	defer { os.rmdir_all(dir) or {} }
	mut store := new_notes_store(dir)!
	if _ := store.add('T', 'c', 'x'.repeat(max_tag_len + 1)) {
		assert false, 'long tag accepted'
	}
	if _ := store.add('T', 'c', 'a,b') {
		assert false, 'tag with a comma accepted'
	}
	too_many := []string{len: max_tags + 1, init: 'tag${index}'}
	if _ := store.add('T', 'c', ...too_many) {
		assert false, 'too many tags accepted'
	}
	assert store.list() == '[]'
}

fn export_fixture() []Note {
	return [
		Note{
			id:         3
			title:      'Courses'
			content:    'Pain\nLait'
			created_at: 1797800000000
			tags:       ['maison', 'à faire']
		},
		Note{
			id:         2
			title:      'Idée'
			content:    'Une appli'
			created_at: 1797700000000
			updated_at: 1797790000000
			pinned:     true
		},
	]
}

fn test_export_json_is_a_complete_backup() {
	now := time.unix_milli(1797900000000)
	text := export_text(export_fixture(), 'json', now)!
	doc := json2.decode[ExportDocument](text)!
	assert doc.app == app_id && doc.version == 1 && doc.exported_at == 1797900000000
	assert doc.notes == export_fixture()
	assert text.contains('\n  ') // indented, readable
}

fn test_export_markdown_lists_pinned_first_with_details() {
	now := time.unix_milli(1797900000000)
	md := export_text(export_fixture(), 'markdown', now)!
	assert md.starts_with('# Mini Notes\n\n_2 notes, exportées le ')
	assert md.index('## Idée') or { -1 } < md.index('## Courses') or { -1 } // pinned first
	assert md.contains('_Épinglée · Créée le ${format_date(1797700000000)} · modifiée le ${format_date(1797790000000)}_')
	assert md.contains('#maison #à_faire')
	assert md.contains('Pain  \nLait') // Markdown line break
	if _ := export_text(export_fixture(), 'pdf', now) {
		assert false, 'unknown format accepted'
	}
}

fn test_export_file_names_never_overwrite() {
	dir := temp_dir('export_names')
	os.mkdir_all(dir)!
	defer { os.rmdir_all(dir) or {} }
	now := time.now()
	name := export_file_name('markdown', now)
	assert name.starts_with('mini-notes-') && name.ends_with('.md')
	assert export_file_name('json', now).ends_with('.json')
	first := unique_path(dir, name)
	os.write_file(first, 'x')!
	second := unique_path(dir, name)
	assert second == os.join_path(dir, name.replace('.md', '-2.md'))
	os.write_file(second, 'x')!
	assert unique_path(dir, name).ends_with('-3.md')
}

fn test_xdg_download_dir() {
	conf := '# comment\nXDG_DESKTOP_DIR="\$HOME/Bureau"\nXDG_DOWNLOAD_DIR="\$HOME/Téléchargements"\n'
	assert xdg_download_dir(conf, '/home/u') == '/home/u/Téléchargements'
	assert xdg_download_dir('XDG_DOWNLOAD_DIR="\$HOME/"', '/home/u') == '/home/u/'
	assert xdg_download_dir('XDG_DOWNLOAD_DIR="\$HOME"', '/home/u') == ''
	assert xdg_download_dir('', '/home/u') == ''
}

fn test_handle_export_rejects_bad_payloads() {
	dir := temp_dir('export_payload')
	defer { os.rmdir_all(dir) or {} }
	store := new_notes_store(dir)!
	if _ := handle_export(store, '{"format":"pdf"}') {
		assert false, 'unknown format accepted'
	}
	if _ := handle_export(store, 'nope') {
		assert false, 'invalid payload accepted'
	}
}
