import assert from 'node:assert/strict'
import { test } from 'node:test'
import { convert, currencyGroups, currencyName, formatAmount, isStale, parseAmount } from './currency.js'

const rates = { EUR: 1, USD: 1.25, XOF: 655.957, GBP: 0.8, ZAR: 20, ALL: 90 }
/** Intl uses narrow no-break spaces between thousands. */
const plain = (/** @type {string} */ s) => s.replace(/\s/g, ' ')

test('parseAmount reads French and English notations', () => {
  const cases = {
    '100': 100, '1 234,5': 1234.5, '1\u202f234,50': 1234.5, '1234.5': 1234.5,
    '1.234,50': 1234.5, '1,234.50': 1234.5, '1.000.000': 1000000, '12,': 12, ',5': 0.5, '0': 0,
  }
  for (const [text, value] of Object.entries(cases)) assert.equal(parseAmount(text), value, text)
})

test('parseAmount rejects everything else', () => {
  for (const text of ['', ' ', 'abc', '-5', '1e9', '1,2.3,4', ',', '9'.repeat(16)]) {
    assert.equal(parseAmount(text), null, text)
  }
})

test('convert goes through the base currency', () => {
  assert.equal(convert(100, 'EUR', 'USD', rates), 125)
  assert.equal(convert(125, 'USD', 'EUR', rates), 100)
  assert.equal(convert(125, 'USD', 'GBP', rates), 80)
  assert.equal(convert(0.1, 'USD', 'USD', rates), 0.1)
  assert.equal(convert(1, 'EUR', 'ABC', rates), null)
})

test('formatAmount follows each currency', () => {
  assert.equal(plain(formatAmount(1234.5, 'EUR')), '1 234,50')
  assert.equal(plain(formatAmount(65595.7, 'XOF')), '65 596')
  assert.equal(formatAmount(100, 'EUR'), '100')
  assert.equal(formatAmount(0, 'EUR'), '0')
  assert.equal(formatAmount(0.0015245, 'EUR'), '0,001525') // not 0,00
  assert.equal(formatAmount(655.957, 'XOF', true), '655,957')
})

test('currencyGroups lists common currencies first, others by name', () => {
  const { common, others } = currencyGroups(rates)
  assert.deepEqual(common, ['EUR', 'USD', 'GBP', 'XOF'])
  assert.deepEqual(others, ['ALL', 'ZAR']) // Lek albanais, Rand sud-africain
  assert.equal(currencyName('EUR'), 'Euro')
})

test('isStale follows the date announced by the service', () => {
  const table = { base: 'EUR', updated_at: 1000, next_update_at: 5000, rates }
  assert.equal(isStale(table, 4999), false)
  assert.equal(isStale(table, 5000), true)
})
