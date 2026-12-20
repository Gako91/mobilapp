// Notes access: native V commands inside Vulpi, localStorage in a plain
// browser (npm run dev).
import { invoke, isBridgeAvailable, listen } from '@vulpi-apps/api'

/**
 * @typedef {{ id: number, title: string, content: string, created_at: number }} Note
 * @typedef {{ action: 'added' | 'deleted', id: number, count: number }} NotesChanged
 */

const STORAGE_KEY = 'mini-notes'

/** @param {unknown} raw */
function parse(raw) {
  return typeof raw === 'string' ? JSON.parse(raw) : raw
}

/** @returns {Note[]} */
function readLocal() {
  try {
    return JSON.parse(localStorage.getItem(STORAGE_KEY) ?? '[]')
  } catch {
    return []
  }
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
 * @param {string} title
 * @param {string} content
 * @returns {Promise<Note>}
 */
export async function addNote(title, content) {
  if (isNative) {
    return parse(await invoke('notes.add', JSON.stringify({ title, content })))
  }
  const notes = readLocal()
  const now = Date.now()
  const note = { id: Math.max(now, (notes[0]?.id ?? 0) + 1), title, content, created_at: now }
  writeLocal([note, ...notes])
  return note
}

/** @param {number} id */
export async function deleteNote(id) {
  if (isNative) {
    await invoke('notes.delete', String(id))
    return
  }
  writeLocal(readLocal().filter((n) => n.id !== id))
}

/**
 * Subscribes to the `notes.changed` event that V pushes after every change.
 * Outside Vulpi there is no native side, so nothing is ever emitted.
 * @param {(change: NotesChanged) => void} callback
 * @returns {() => void} unsubscribe
 */
export function onNotesChanged(callback) {
  if (!isNative) return () => {}
  return listen('notes.changed', (payload) => callback(parse(payload)))
}
