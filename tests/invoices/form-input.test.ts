import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import { messageFor } from '../../src/lib/invoices/errors.ts'
import { countTextLength, readOptionalDate, readText } from '../../src/lib/invoices/form-input.ts'

function form(fields: Record<string, string>): FormData {
  const formData = new FormData()
  for (const [name, value] of Object.entries(fields)) {
    formData.set(name, value)
  }
  return formData
}

describe('readOptionalDate', () => {
  it('rejects a day the month does not have', () => {
    assert.equal(readOptionalDate(form({ due_date: '2026-02-31' }), 'due_date'), undefined)
  })

  it('rejects Feb 29 in a non-leap year', () => {
    assert.equal(readOptionalDate(form({ paid_date: '2025-02-29' }), 'paid_date'), undefined)
  })

  it('accepts a leap day', () => {
    assert.equal(readOptionalDate(form({ due_date: '2028-02-29' }), 'due_date'), '2028-02-29')
  })

  it('accepts a normal date, trimmed', () => {
    assert.equal(readOptionalDate(form({ due_date: ' 2026-10-13 ' }), 'due_date'), '2026-10-13')
  })

  it('rejects a value that is not a yyyy-MM-dd date', () => {
    assert.equal(readOptionalDate(form({ due_date: '13/10/2026' }), 'due_date'), undefined)
  })

  it('reads a blank, whitespace or missing date as null', () => {
    assert.equal(readOptionalDate(form({ due_date: '' }), 'due_date'), null)
    assert.equal(readOptionalDate(form({ due_date: '   ' }), 'due_date'), null)
    assert.equal(readOptionalDate(form({}), 'due_date'), null)
  })
})

describe('invalid date refusals', () => {
  it('tell the admin to enter a valid due or paid date', () => {
    assert.equal(messageFor('invalid_due_date'), 'Enter a valid date.')
    assert.equal(messageFor('invalid_paid_date'), 'Enter a valid date.')
  })
})

describe('countTextLength', () => {
  it('counts plain text one per character', () => {
    assert.equal(countTextLength('Paid by e-transfer'), 18)
  })

  it('counts a line feed as one character', () => {
    assert.equal(countTextLength('ab\ncd'), 5)
  })

  it('counts a CRLF line break as one character, the way the browser submits a textarea', () => {
    assert.equal(countTextLength('ab\r\ncd\r\nef'), 8)
  })

  it('counts a lone carriage return as one character', () => {
    assert.equal(countTextLength('ab\rcd'), 5)
  })

  it('counts an emoji as one character, as Postgres char_length does', () => {
    assert.equal(countTextLength('ok 👍'), 4)
  })
})

describe('readText', () => {
  const NOTE_CAP = 2000

  it('accepts a note at the cap whose CRLF line breaks would push its raw length past it, unchanged', () => {
    const note = `${'a'.repeat(998)}\r\n${'b'.repeat(998)}\r\nen`
    assert.equal(note.length, 2002)

    assert.equal(readText(form({ internal_note: note }), 'internal_note', NOTE_CAP), note)
  })

  it('refuses a note one counted character over the cap', () => {
    const note = `${'a'.repeat(998)}\r\n${'b'.repeat(998)}\r\nend`

    assert.equal(readText(form({ notes: note }), 'notes', NOTE_CAP), undefined)
  })

  it('accepts 2000 plain characters and refuses 2001', () => {
    assert.equal(readText(form({ notes: 'a'.repeat(2000) }), 'notes', NOTE_CAP), 'a'.repeat(2000))
    assert.equal(readText(form({ notes: 'a'.repeat(2001) }), 'notes', NOTE_CAP), undefined)
  })

  it('trims the value and measures it after trimming', () => {
    assert.equal(readText(form({ notes: `  ${'a'.repeat(2000)}\r\n` }), 'notes', NOTE_CAP), 'a'.repeat(2000))
  })

  it('reads a missing field as an empty string', () => {
    assert.equal(readText(form({}), 'notes', NOTE_CAP), '')
  })
})
