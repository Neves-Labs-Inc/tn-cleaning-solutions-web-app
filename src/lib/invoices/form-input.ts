import { isCalendarDate } from '../dates/calendar.ts'

// A blank date is null; one that isn't a real calendar day is undefined, which the action refuses.
export function readOptionalDate(formData: FormData, name: string): string | null | undefined {
  const value = String(formData.get(name) ?? '').trim()
  if (!value) return null

  return isCalendarDate(value) ? value : undefined
}

const CRLF = /\r\n/g

// Counts as the invoices CHECK does: a CRLF line break (how browsers submit a textarea) once, and
// by code point like char_length, so an emoji is one.
export function countTextLength(value: string): number {
  return [...value.replace(CRLF, '\n')].length
}

// The trimmed field, or undefined (which the action refuses) when it's over maxLength as counted above.
export function readText(formData: FormData, name: string, maxLength: number): string | undefined {
  const value = String(formData.get(name) ?? '').trim()
  return countTextLength(value) <= maxLength ? value : undefined
}
