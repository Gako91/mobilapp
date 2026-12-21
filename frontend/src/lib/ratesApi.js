// Exchange rates access: V downloads and keeps them inside Vulpi; a plain
// browser (npm run dev) fetches them itself and uses localStorage.
import { invoke, isBridgeAvailable, listen } from '@vulpi-apps/api'

/**
 * @typedef {import('./currency.js').Rates} Rates
 * @typedef {{ ok: boolean, error: string }} RatesChanged
 */

const RATES_URL = 'https://open.er-api.com/v6/latest/EUR'
const STORAGE_KEY = 'mini-notes-rates'
const PAIR_KEY = 'mini-notes-currencies'

/** Page of the rates service; its free plan requires this link. */
export const SOURCE_URL = 'https://www.exchangerate-api.com'

const isNative = isBridgeAvailable()

/** @param {unknown} raw */
const parse = (raw) => (typeof raw === 'string' ? JSON.parse(raw) : raw)

/** Listeners of the local stand-in for `rates.changed` (browser only). */
const localListeners = new Set()

/**
 * The saved rates; `rates` is empty if none were ever downloaded.
 * @returns {Promise<Rates>}
 */
export async function getRates() {
  if (isNative) return parse(await invoke('rates.get'))
  return JSON.parse(
    localStorage.getItem(STORAGE_KEY) ?? '{"base":"","updated_at":0,"next_update_at":0,"rates":{}}',
  )
}

/** Starts a download; `rates.changed` tells when it ends. */
export async function refreshRates() {
  if (isNative) {
    await invoke('rates.refresh')
    return
  }
  /** @type {RatesChanged} */
  let result = { ok: true, error: '' }
  try {
    const reply = await (await fetch(RATES_URL)).json()
    if (reply.result !== 'success') throw new Error('invalid reply')
    const table = {
      base: reply.base_code,
      updated_at: reply.time_last_update_unix * 1000,
      next_update_at: reply.time_next_update_unix * 1000,
      rates: reply.rates,
    }
    localStorage.setItem(STORAGE_KEY, JSON.stringify(table))
  } catch (e) {
    result = { ok: false, error: String(e) }
  }
  for (const listener of localListeners) listener(result)
}

/**
 * @param {(change: RatesChanged) => void} callback
 * @returns {() => void} unsubscribe
 */
export function onRatesChanged(callback) {
  if (!isNative) {
    localListeners.add(callback)
    return () => localListeners.delete(callback)
  }
  return listen('rates.changed', (payload) => callback(parse(payload)))
}

/**
 * Click handler of the attribution link: the WebView does not leave the
 * app, so V opens the page (browser on desktop, share sheet on mobile).
 * @param {MouseEvent} event
 */
export function openSource(event) {
  if (!isNative) return
  event.preventDefault()
  invoke('rates.open_source').catch(() => {})
}

/** @returns {{ from: string, to: string }} the pair used last time */
export function loadPair() {
  try {
    const pair = JSON.parse(localStorage.getItem(PAIR_KEY) ?? 'null')
    if (typeof pair?.from === 'string' && typeof pair?.to === 'string') return pair
  } catch {
    // Storage unavailable or damaged: use the default.
  }
  return { from: 'EUR', to: 'USD' }
}

/**
 * @param {string} from
 * @param {string} to
 */
export function savePair(from, to) {
  try {
    localStorage.setItem(PAIR_KEY, JSON.stringify({ from, to }))
  } catch {
    // Storage unavailable: the choice lasts until the app closes.
  }
}
