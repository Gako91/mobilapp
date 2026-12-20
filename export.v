// Exporting notes to a file: JSON (a full backup) or Markdown (readable
// text). On Android and iOS the file is written to the app cache and handed
// to the system share sheet; elsewhere it is saved in the downloads folder.
module main

import json2
import os
import strings
import time
import vulpi.plugins.osinfo
import vulpi.plugins.share

const export_formats = ['json', 'markdown']

// ExportRequest is the payload of `notes.export`.
struct ExportRequest {
	format string
}

// ExportResult is the reply of `notes.export`.
struct ExportResult {
	path   string // where the file was written
	shared bool   // true if the share sheet was opened with the file
}

// ExportDocument is the JSON export: the notes plus what is needed to
// recognize the file later.
struct ExportDocument {
	app         string
	version     int
	exported_at i64 // Unix time in milliseconds
	notes       []Note
}

// export_text renders `notes` in `format` ("json" or "markdown").
fn export_text(notes []Note, format string, now time.Time) !string {
	return match format {
		'json' { export_json(notes, now) }
		'markdown' { export_markdown(notes, now) }
		else { error('mobilapp: unknown export format "${format}"') }
	}
}

fn export_json(notes []Note, now time.Time) string {
	doc := ExportDocument{
		app:         app_id
		version:     1
		exported_at: now.unix_milli()
		notes:       notes
	}
	return json2.encode(doc, prettify: true) + '\n'
}

// export_markdown lists pinned notes first, as the app shows them.
fn export_markdown(notes []Note, now time.Time) string {
	mut sorted := notes.filter(it.pinned)
	sorted << notes.filter(!it.pinned)
	mut sb := strings.new_builder(1024)
	sb.writeln('# Mini Notes')
	sb.writeln('')
	sb.writeln('_${notes.len} notes, exportées le ${format_date(now.unix_milli())}_')
	for n in sorted {
		sb.writeln('')
		sb.writeln('---')
		sb.writeln('')
		sb.writeln('## ${n.title}')
		sb.writeln('')
		mut meta := []string{}
		if n.pinned {
			meta << 'Épinglée'
		}
		meta << 'Créée le ${format_date(n.created_at)}'
		if n.updated_at > 0 {
			meta << 'modifiée le ${format_date(n.updated_at)}'
		}
		if n.tags.len > 0 {
			meta << n.tags.map('#' + it.replace(' ', '_')).join(' ')
		}
		sb.writeln('_${meta.join(' · ')}_')
		sb.writeln('')
		// Two trailing spaces: a Markdown line break, so that the note's own
		// line breaks survive rendering.
		sb.writeln(n.content.split_into_lines().join('  \n'))
	}
	return sb.str()
}

fn format_date(ms i64) string {
	return time.unix_milli(ms).local().custom_format('DD/MM/YYYY')
}

// export_file_name is e.g. "mini-notes-2026-12-20.md".
fn export_file_name(format string, now time.Time) string {
	ext := if format == 'markdown' { 'md' } else { 'json' }
	return 'mini-notes-${now.local().custom_format('YYYY-MM-DD')}.${ext}'
}

// unique_path returns `dir/name`, or `dir/stem-2.ext`, `-3`... if taken, so
// that an export never overwrites an earlier file.
fn unique_path(dir string, name string) string {
	mut path := os.join_path(dir, name)
	ext := os.file_ext(name)
	stem := name.all_before_last(ext)
	mut n := 2
	for os.exists(path) {
		path = os.join_path(dir, '${stem}-${n}${ext}')
		n++
	}
	return path
}

// xdg_download_dir reads XDG_DOWNLOAD_DIR from the content of
// ~/.config/user-dirs.dirs (e.g. "$HOME/Téléchargements" on a French
// desktop); it returns '' when the entry is missing.
fn xdg_download_dir(user_dirs string, home string) string {
	for line in user_dirs.split_into_lines() {
		l := line.trim_space()
		if !l.starts_with('XDG_DOWNLOAD_DIR=') {
			continue
		}
		value := l.all_after('=').trim('"')
		dir := value.replace('\$HOME', home)
		return if dir == home || dir == '' { '' } else { dir }
	}
	return ''
}

// download_dir is where desktop exports go: the XDG downloads folder,
// else ~/Downloads, else the home folder.
fn download_dir() string {
	home := os.home_dir()
	user_dirs := os.read_file(os.join_path(home, '.config', 'user-dirs.dirs')) or { '' }
	for dir in [xdg_download_dir(user_dirs, home), os.join_path(home, 'Downloads')] {
		if dir != '' && os.is_dir(dir) {
			return dir
		}
	}
	return home
}

// export_notes writes the export file and, on mobile, opens the share sheet.
fn export_notes(notes []Note, format string) !ExportResult {
	now := time.now()
	text := export_text(notes, format, now)!
	name := export_file_name(format, now)
	if share.can_share() {
		// The share sheet reads the file through Vulpi's FileProvider, which
		// serves the app cache. Only the latest export is kept there.
		cache := osinfo.standard_dirs().cache_dir
		if cache == '' {
			return error('mobilapp: no cache directory to export to')
		}
		dir := os.join_path(cache, 'exports')
		os.rmdir_all(dir) or {}
		os.mkdir_all(dir, mode: 0o700)!
		path := os.join_path(dir, name)
		os.write_file(path, text)!
		share.share(title: 'Mini Notes', files: [path])!
		return ExportResult{
			path:   path
			shared: true
		}
	}
	path := unique_path(download_dir(), name)
	os.write_file(path, text)!
	return ExportResult{
		path: path
	}
}

// handle_export decodes a `notes.export` payload: {"format": "json"}.
fn handle_export(store &NotesStore, payload string) !string {
	req := json2.decode[ExportRequest](payload) or {
		return error('mobilapp: invalid notes.export payload')
	}
	if req.format !in export_formats {
		return error('mobilapp: unknown export format "${req.format}"')
	}
	return json2.encode(export_notes(store.notes, req.format)!)
}
