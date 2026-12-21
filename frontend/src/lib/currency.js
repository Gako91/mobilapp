// Currency arithmetic and formatting: pure functions, no I/O.

/**
 * How much of each currency one unit of `base` buys. `rates` is empty
 * until the first download.
 * @typedef {{ base: string, updated_at: number, next_update_at: number, rates: Record<string, number> }} Rates
 */

/** Offered first in the lists; every other currency follows by name. */
export const COMMON_CURRENCIES = ['EUR', 'USD', 'GBP', 'CHF', 'CAD', 'XOF', 'XAF', 'MAD', 'JPY', 'CNY']

/**
 * Reads an amount as typed: "1 234,5", "1234.5", "1.234,50", "1,234.50".
 * With both signs the last one is the decimal separator; a sign that
 * repeats separates thousands. Returns null if this is not an amount.
 * @param {string} text
 * @returns {number | null}
 */
export function parseAmount(text) {
  let t = text.replace(/[\s'’]/g, '')
  const comma = t.lastIndexOf(',')
  const dot = t.lastIndexOf('.')
  if (comma >= 0 && dot >= 0) {
    t = comma > dot ? t.replaceAll('.', '').replace(',', '.') : t.replaceAll(',', '')
  } else if (t.split(',').length > 2) {
    t = t.replaceAll(',', '')
  } else if (t.split('.').length > 2) {
    t = t.replaceAll('.', '')
  } else {
    t = t.replace(',', '.')
  }
  if (!/^(\d{1,15}(\.\d*)?|\.\d+)$/.test(t)) return null
  return Number(t)
}

/**
 * Converts through the base currency. Returns null if a rate is missing.
 * @param {number} amount
 * @param {string} from
 * @param {string} to
 * @param {Record<string, number>} rates
 * @returns {number | null}
 */
export function convert(amount, from, to, rates) {
  if (!rates[from] || !rates[to]) return null
  if (from === to) return amount
  return (amount / rates[from]) * rates[to]
}

/**
 * Formats a value with the currency's usual decimals ("1 234,50", or no
 * decimals for XOF). Small values, and rates (`precise`), keep enough
 * digits to mean something instead of showing 0.
 * @param {number} value
 * @param {string} currency
 * @param {boolean} [precise]
 */
export function formatAmount(value, currency, precise = false) {
  const { maximumFractionDigits: digits = 2 } = new Intl.NumberFormat('fr-FR', {
    style: 'currency',
    currency,
  }).resolvedOptions()
  if (value > 0 && value < (precise ? 1 : 10 ** -digits)) {
    return new Intl.NumberFormat('fr-FR', { maximumSignificantDigits: 4 }).format(value)
  }
  if (precise) return new Intl.NumberFormat('fr-FR', { maximumFractionDigits: 4 }).format(value)
  return new Intl.NumberFormat('fr-FR', {
    minimumFractionDigits: Number.isInteger(value) ? 0 : digits,
    maximumFractionDigits: digits,
  }).format(value)
}

const names = new Intl.DisplayNames('fr', { type: 'currency' })

/**
 * French name of a currency, or its code if unknown.
 * @param {string} code
 */
export function currencyName(code) {
  const name = names.of(code) ?? code
  return name.charAt(0).toUpperCase() + name.slice(1)
}

/**
 * Splits the available currencies into the common ones and the others,
 * the latter sorted by French name.
 * @param {Record<string, number>} rates
 */
export function currencyGroups(rates) {
  const collator = new Intl.Collator('fr')
  return {
    common: COMMON_CURRENCIES.filter((c) => rates[c]),
    others: Object.keys(rates)
      .filter((c) => !COMMON_CURRENCIES.includes(c))
      .sort((a, b) => collator.compare(currencyName(a), currencyName(b))),
  }
}

/**
 * True if newer rates should be available.
 * @param {Rates} table
 * @param {number} now
 */
export function isStale(table, now) {
  return now >= (table.next_update_at || table.updated_at + 24 * 3600 * 1000)
}
