import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import { DELETE_REVALIDATED_PATHS } from '../../src/lib/appointments/delete-revalidation.ts'

describe('DELETE_REVALIDATED_PATHS', () => {
  it('refreshes the Appointments list and the Dashboard', () => {
    assert.ok(DELETE_REVALIDATED_PATHS.includes('/solutions/appointments'))
    assert.ok(DELETE_REVALIDATED_PATHS.includes('/solutions/dashboard'))
  })

  it('never revalidates a visit page, which would re-render the deleted visit into a 404', () => {
    const visitPages = DELETE_REVALIDATED_PATHS.filter((path) =>
      path.startsWith('/solutions/appointments/'),
    )
    assert.deepEqual(visitPages, [])
  })
})
