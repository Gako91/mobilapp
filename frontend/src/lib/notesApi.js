// Notes access: native V commands inside Vulpi, localStorage in a plain
// browser (npm run dev).
import { invoke, isBridgeAvailable, listen } from '@vulpi-apps/api'

/**
 * @typedef {{ id: number, title: string, content: string, created_at: number, updated_at: number, pinned: boolean, tags: string[] }} Note
 * @typedef {{ action: 'added' | 'updated' | 'deleted' | 'restored' | 'pinned' | 'unpinned', id: number, count: number }} NotesChanged
 * @typedef {'newest' | 'oldest' | 'modified' | 'title'} SortOrder
 * @typedef {'json' | 'markdown'} ExportFormat
 * @typedef {{ path: string, shared: boolean }} ExportResult
 */

const STORAGE_KEY = 'mini-notes'

/** Listeners of the local stand-in for `notes.changed` (browser only). */
const localListeners = new Set()

/**
 * Outside Vulpi, plays the part of V: announces a change to the listeners.
 * @param {NotesChanged['action']} action
 * @param {number} id
 * @param {number} count
 */
function emitLocal(action, id, count) {
  for (const listener of localListeners) listener({ action, id, count })
}

/** @param {unknown} raw */
function parse(raw) {
  return typeof raw === 'string' ? JSON.parse(raw) : raw
}

/** @returns {Note[]} */
function readLocal() {
  try {
    const notes = JSON.parse(localStorage.getItem(STORAGE_KEY) ?? '[]')
    return notes.map((/** @type {Note} */ n) => ({ ...n, tags: n.tags ?? [] }))
  } catch {
    return []
  }
}

/**
 * Browser stand-in for V's tag cleaning: drops case-insensitive duplicates.
 * @param {string[]} tags
 */
function dedupeTags(tags) {
  const seen = new Set()
  return tags.filter((t) => !seen.has(t.toLowerCase()) && seen.add(t.toLowerCase()))
}

/** @param {Note[]} notes */
function writeLocal(notes) {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(notes))
}

export const isNative = isBridgeAvailable()

/** @returns {Promise<Note[]>} */
export async function listNotes() {
  if (isNative) return parse(await invoke('notes.list'))
  return readLocal()
}

/**
 * Splits "travail, #idées" into ["travail", "idées"]. V cleans tags again
 * (spaces, duplicates, limits): this only parses the input field.
 * @param {string} text
 * @returns {string[]}
 */
export function parseTags(text) {
  return text
    .split(',')
    .map((t) => t.trim().replace(/^#+/, '').replace(/\s+/g, ' '))
    .filter(Boolean)
}

/**
 * @param {string} title
 * @param {string} content
 * @param {string[]} [tags]
 * @returns {Promise<Note>}
 */
export async function addNote(title, content, tags = []) {
  if (isNative) {
    return parse(await invoke('notes.add', JSON.stringify({ title, content, tags })))
  }
  const notes = readLocal()
  const now = Date.now()
  const note = {
    id: Math.max(now, (notes[0]?.id ?? 0) + 1),
    title,
    content,
    created_at: now,
    updated_at: 0,
    pinned: false,
    tags: dedupeTags(tags),
  }
  writeLocal([note, ...notes])
  emitLocal('added', note.id, notes.length + 1)
  return note
}

/**
 * Replaces a note's title, content and tags.
 * @param {number} id
 * @param {string} title
 * @param {string} content
 * @param {string[]} [tags]
 * @returns {Promise<Note>}
 */
export async function updateNote(id, title, content, tags = []) {
  if (isNative) {
    return parse(await invoke('notes.update', JSON.stringify({ id, title, content, tags })))
  }
  const notes = readLocal()
  const idx = notes.findIndex((n) => n.id === id)
  if (idx < 0) throw new Error(`no note with id ${id}`)
  const note = { ...notes[idx], title, content, tags: dedupeTags(tags), updated_at: Date.now() }
  notes[idx] = note
  writeLocal(notes)
  emitLocal('updated', id, notes.length)
  return note
}

/**
 * Pins or unpins a note.
 * @param {number} id
 * @param {boolean} pinned
 * @returns {Promise<Note>}
 */
export async function pinNote(id, pinned) {
  if (isNative) return parse(await invoke('notes.pin', JSON.stringify({ id, pinned })))
  const notes = readLocal()
  const idx = notes.findIndex((n) => n.id === id)
  if (idx < 0) throw new Error(`no note with id ${id}`)
  notes[idx] = { ...notes[idx], pinned }
  writeLocal(notes)
  emitLocal(pinned ? 'pinned' : 'unpinned', id, notes.length)
  return notes[idx]
}

/**
 * Puts back a deleted note, with its id and dates (undo of a deletion).
 * @param {Note} note
 * @returns {Promise<Note>}
 */
export async function restoreNote(note) {
  if (isNative) return parse(await invoke('notes.restore', JSON.stringify(note)))
  const notes = readLocal()
  if (notes.some((n) => n.id === note.id)) throw new Error(`a note with id ${note.id} already exists`)
  const merged = insertNewestFirst(notes, note)
  writeLocal(merged)
  emitLocal('restored', note.id, merged.length)
  return note
}

/**
 * Returns a copy of `notes` (newest first) with `note` at its place.
 * @param {Note[]} notes
 * @param {Note} note
 * @returns {Note[]}
 */
export function insertNewestFirst(notes, note) {
  const idx = notes.findIndex((n) => n.id < note.id)
  return idx < 0 ? [...notes, note] : [...notes.slice(0, idx), note, ...notes.slice(idx)]
}

/** @param {number} id */
export async function deleteNote(id) {
  if (isNative) {
    await invoke('notes.delete', String(id))
    return
  }
  const notes = readLocal().filter((n) => n.id !== id)
  writeLocal(notes)
  emitLocal('deleted', id, notes.length)
}

/**
 * Subscribes to the `notes.changed` event that V pushes after every change.
 * Outside Vulpi, the localStorage functions above emit it instead.
 * @param {(change: NotesChanged) => void} callback
 * @returns {() => void} unsubscribe
 */
export function onNotesChanged(callback) {
  if (!isNative) {
    localListeners.add(callback)
    return () => localListeners.delete(callback)
  }
  return listen('notes.changed', (payload) => callback(parse(payload)))
}

/**
 * Lowercases text and strips accents, so that "ete" finds "Été".
 * @param {string} text
 */
function fold(text) {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()
}

/**
 * Keeps the notes whose title, content or tags contain every word of `query`,
 * ignoring case and accents.
 * @param {Note[]} notes
 * @param {string} query
 * @returns {Note[]}
 */
export function searchNotes(notes, query) {
  const words = fold(query).split(/\s+/).filter(Boolean)
  if (words.length === 0) return notes
  return notes.filter((note) => {
    const text = fold(`${note.title}\n${note.content}\n${(note.tags ?? []).join('\n')}`)
    return words.every((word) => text.includes(word))
  })
}

/** Sort orders offered to the user, with their French labels. */
export const SORT_ORDERS = /** @type {const} */ ([
  ['newest', 'Plus récentes'],
  ['oldest', 'Plus anciennes'],
  ['modified', 'Modifiées récemment'],
  ['title', 'Titre (A → Z)'],
])

const titleCollator = new Intl.Collator('fr', { sensitivity: 'base', numeric: true })

/** @type {Record<SortOrder, (a: Note, b: Note) => number>} */
const compare = {
  newest: (a, b) => b.id - a.id,
  oldest: (a, b) => a.id - b.id,
  modified: (a, b) =>
    Math.max(b.updated_at, b.created_at) - Math.max(a.updated_at, a.created_at) || b.id - a.id,
  title: (a, b) => titleCollator.compare(a.title, b.title) || b.id - a.id,
}

/**
 * Returns a sorted copy of `notes`: pinned notes first, each group in `order`.
 * @param {Note[]} notes
 * @param {SortOrder} order
 * @returns {Note[]}
 */
export function sortNotes(notes, order) {
  const cmp = compare[order] ?? compare.newest
  return [...notes].sort((a, b) => Number(b.pinned) - Number(a.pinned) || cmp(a, b))
}

const SORT_KEY = 'mini-notes-sort'

/**
 * The sort order chosen last time (a display preference, kept in the
 * WebView's localStorage), or 'newest'.
 * @returns {SortOrder}
 */
export function loadSortOrder() {
  try {
    const saved = localStorage.getItem(SORT_KEY)
    if (SORT_ORDERS.some(([value]) => value === saved)) return /** @type {SortOrder} */ (saved)
  } catch {
    // Storage unavailable: use the default.
  }
  return 'newest'
}

/** @param {SortOrder} order */
export function saveSortOrder(order) {
  try {
    localStorage.setItem(SORT_KEY, order)
  } catch {
    // Storage unavailable: the choice lasts until the app closes.
  }
}

/**
 * Every tag in use, with how many notes carry it, sorted by name. Tags that
 * differ only by case or accents are counted together.
 * @param {Note[]} notes
 * @returns {{ tag: string, count: number }[]}
 */
export function allTags(notes) {
  /** @type {Map<string, { tag: string, count: number }>} */
  const byKey = new Map()
  for (const note of notes) {
    for (const tag of note.tags ?? []) {
      const key = fold(tag)
      const entry = byKey.get(key)
      if (entry) entry.count++
      else byKey.set(key, { tag, count: 1 })
    }
  }
  return [...byKey.values()].sort((a, b) => titleCollator.compare(a.tag, b.tag))
}

/**
 * Keeps the notes carrying `tag` (ignoring case and accents); all notes if
 * `tag` is empty.
 * @param {Note[]} notes
 * @param {string} tag
 * @returns {Note[]}
 */
export function filterByTag(notes, tag) {
  if (!tag) return notes
  const key = fold(tag)
  return notes.filter((note) => (note.tags ?? []).some((t) => fold(t) === key))
}

/**
 * Exports every note. In Vulpi, V writes the file and opens the share sheet
 * (mobile) or saves it in the downloads folder (desktop). In a plain
 * browser the JSON backup is downloaded; Markdown needs the native side.
 * @param {ExportFormat} format
 * @returns {Promise<ExportResult>}
 */
export async function exportNotes(format) {
  if (isNative) return parse(await invoke('notes.export', JSON.stringify({ format })))
  if (format !== 'json') throw new Error('export Markdown disponible dans l\'application seulement')
  const doc = { app: 'dev.vulpi.mobilapp', version: 1, exported_at: Date.now(), notes: readLocal() }
  const name = `mini-notes-${new Date().toISOString().slice(0, 10)}.json`
  const url = URL.createObjectURL(new Blob([JSON.stringify(doc, null, 2) + '\n'], { type: 'application/json' }))
  const link = Object.assign(document.createElement('a'), { href: url, download: name })
  link.click()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
  return { path: name, shared: false }
}

/**
 * A stable hue (0-359) for a tag, so that each tag keeps its color.
 * Tags differing only by case or accents share it.
 * @param {string} tag
 */
export function tagHue(tag) {
  let h = 0
  for (const ch of fold(tag)) h = (Math.imul(h, 31) + (ch.codePointAt(0) ?? 0)) >>> 0
  return h % 360
}
