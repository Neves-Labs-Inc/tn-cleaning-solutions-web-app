import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import { quietClientMeta } from '../../src/lib/helpers/dashboard.ts'

describe('quietClientMeta', () => {
  it('shows the last visit date and the days quiet', () => {
    assert.equal(quietClientMeta({ last_visit_date: '2026-11-02', days_quiet: 45 }), 'Last visit Mon, Nov 2 · 45 days')
  })

  it('says "No visits yet" when the client has no visit', () => {
    assert.equal(quietClientMeta({ last_visit_date: null, days_quiet: 31 }), 'No visits yet · 31 days')
  })
})
