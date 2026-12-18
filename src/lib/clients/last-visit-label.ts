// The Last visit text on the Clients list. Relative imports only, so
// `node --test` can load it.

import { formatDateOnly } from "../invoices/view.ts";

export type LastVisitFields = {
  last_visit_date: string | null;
  next_visit_date: string | null;
  days_quiet: number | null;
};

export type LastVisitLabel = {
  kind: "next" | "ago" | "none";
  text: string;
};

export function pluralDays(count: number): string {
  return `${count} ${count === 1 ? "day" : "days"}`;
}

export function lastVisitLabel(row: LastVisitFields): LastVisitLabel {
  if (row.next_visit_date) {
    return {
      kind: "next",
      text: `Next visit ${formatDateOnly(row.next_visit_date)}`,
    };
  }
  if (row.last_visit_date) {
    const date = formatDateOnly(row.last_visit_date);
    // days_quiet is only null beside a next visit, so this is a safety net.
    const text =
      row.days_quiet === null
        ? date
        : `${date} · ${pluralDays(row.days_quiet)} ago`;
    return { kind: "ago", text };
  }
  return { kind: "none", text: "No visits yet" };
}
