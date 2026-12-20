module main

import json2
import os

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
