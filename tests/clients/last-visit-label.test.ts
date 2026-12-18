import assert from "node:assert/strict";
import { test } from "node:test";

import {
  lastVisitLabel,
  pluralDays,
} from "../../src/lib/clients/last-visit-label.ts";

test("a booked visit reads Next visit with the date", () => {
  assert.deepEqual(
    lastVisitLabel({
      last_visit_date: "2026-09-01",
      next_visit_date: "2026-10-02",
      days_quiet: null,
    }),
    { kind: "next", text: "Next visit Oct 2, 2026" },
  );
});

test("a past visit reads the date and the days ago", () => {
  assert.deepEqual(
    lastVisitLabel({
      last_visit_date: "2026-10-02",
      next_visit_date: null,
      days_quiet: 76,
    }),
    { kind: "ago", text: "Oct 2, 2026 · 76 days ago" },
  );
});

test("one day ago is singular", () => {
  const label = lastVisitLabel({
    last_visit_date: "2026-10-02",
    next_visit_date: null,
    days_quiet: 1,
  });
  assert.equal(label.text, "Oct 2, 2026 · 1 day ago");
});

test("no visits at all reads No visits yet", () => {
  assert.deepEqual(
    lastVisitLabel({
      last_visit_date: null,
      next_visit_date: null,
      days_quiet: 40,
    }),
    { kind: "none", text: "No visits yet" },
  );
});

test("a future baseline with no visits reads No visits yet", () => {
  const label = lastVisitLabel({
    last_visit_date: null,
    next_visit_date: null,
    days_quiet: null,
  });
  assert.equal(label.kind, "none");
});

test("pluralDays pluralises everything but one", () => {
  assert.equal(pluralDays(0), "0 days");
  assert.equal(pluralDays(1), "1 day");
  assert.equal(pluralDays(2), "2 days");
});
