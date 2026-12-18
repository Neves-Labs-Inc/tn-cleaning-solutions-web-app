// The clients overview's URL query, status rules, search, sort and Owed.
// Relative imports only, so `node --test` can load it.

import {
  compareText,
  enumParam,
  matchesSearch,
  parseSort,
  singleParam,
  sortRows,
  sortToParams,
  toSearchParams,
  type SearchParamValue,
  type SortColumns,
  type SortDirection,
} from "../admin/list-query.ts";

export type ClientStatusFilter = "active" | "inactive" | "archived" | "all";
export type ClientQuietFilter = "any" | "30" | "60" | "90";
export type ClientSortKey = "name" | "owed" | "locations" | "quiet";

export type ClientsQuery = {
  query: string;
  status: ClientStatusFilter;
  quiet: ClientQuietFilter;
  sort: ClientSortKey;
  direction: SortDirection;
};

const STATUSES: readonly ClientStatusFilter[] = [
  "active",
  "inactive",
  "archived",
  "all",
];
const DEFAULT_STATUS: ClientStatusFilter = "active";
const QUIET_FILTERS: readonly ClientQuietFilter[] = ["any", "30", "60", "90"];
const DEFAULT_QUIET: ClientQuietFilter = "any";
const DEFAULT_SORT: ClientSortKey = "name";

export type ClientOverviewRow = {
  id: string;
  name: string;
  email: string | null;
  phone: string | null;
  is_active: boolean;
  is_archived: boolean;
  location_count: number;
  // null when the balances didn't load.
  owed_cents: number | null;
  // null when the visits didn't load, or the client isn't quiet.
  last_visit_date: string | null;
  next_visit_date: string | null;
  days_quiet: number | null;
};

export type OwedInvoice = {
  client_id: string;
  total_cents: number;
  status: string;
  is_archived: boolean;
};

export const CLIENT_SORT_COLUMNS: SortColumns<ClientSortKey> = {
  name: { firstDirection: "asc" },
  owed: { firstDirection: "desc" },
  locations: { firstDirection: "desc" },
  quiet: { firstDirection: "desc" },
};

export function parseClientsQuery(
  params: Record<string, SearchParamValue>,
): ClientsQuery {
  const { sort, direction } = parseSort(
    params,
    CLIENT_SORT_COLUMNS,
    DEFAULT_SORT,
  );
  return {
    query: (singleParam(params.q) ?? "").trim(),
    status: enumParam(params.status, STATUSES, DEFAULT_STATUS),
    quiet: enumParam(params.quiet, QUIET_FILTERS, DEFAULT_QUIET),
    sort,
    direction,
  };
}

// Defaults are omitted so the default view keeps a clean URL.
export function clientsQueryToSearchParams(
  query: ClientsQuery,
): URLSearchParams {
  return toSearchParams(
    {
      q: query.query,
      status: query.status,
      quiet: query.quiet,
      ...sortToParams(query, CLIENT_SORT_COLUMNS, DEFAULT_SORT),
    },
    { status: DEFAULT_STATUS, quiet: DEFAULT_QUIET },
  );
}

// Sorting is a view choice, not a filter: only search, status and last visit hide rows.
export function isClientsFilterActive(query: ClientsQuery): boolean {
  return (
    query.query !== "" ||
    query.status !== DEFAULT_STATUS ||
    query.quiet !== DEFAULT_QUIET
  );
}

// The same set as Outstanding: issued, unarchived invoices.
function isOwed(invoice: OwedInvoice): boolean {
  return invoice.status === "issued" && !invoice.is_archived;
}

export function owedByClient(invoices: OwedInvoice[]): Map<string, number> {
  return invoices.filter(isOwed).reduce((owed, invoice) => {
    const sum = (owed.get(invoice.client_id) ?? 0) + invoice.total_cents;
    return owed.set(invoice.client_id, sum);
  }, new Map<string, number>());
}

function matchesStatus(
  row: ClientOverviewRow,
  status: ClientStatusFilter,
): boolean {
  const statusMatches: Record<ClientStatusFilter, boolean> = {
    active: row.is_active && !row.is_archived,
    inactive: !row.is_active && !row.is_archived,
    archived: row.is_archived,
    all: true,
  };
  return statusMatches[status];
}

// Inclusive: exactly N days quiet matches N+. Not quiet (null) never matches.
function matchesQuiet(
  row: ClientOverviewRow,
  quiet: ClientQuietFilter,
): boolean {
  if (quiet === DEFAULT_QUIET) return true;

  return row.days_quiet !== null && row.days_quiet >= Number(quiet);
}

function compareNames(a: ClientOverviewRow, b: ClientOverviewRow): number {
  return compareText(a.name, b.name);
}

const COMPARATORS: Record<
  ClientSortKey,
  (a: ClientOverviewRow, b: ClientOverviewRow) => number
> = {
  name: compareNames,
  // An unavailable balance ranks as $0.
  owed: (a, b) => (a.owed_cents ?? 0) - (b.owed_cents ?? 0),
  locations: (a, b) => a.location_count - b.location_count,
  // Not quiet ranks below every quiet client, so it lands last in desc.
  quiet: (a, b) => {
    if (a.days_quiet === b.days_quiet) return 0;
    if (a.days_quiet === null) return -1;
    if (b.days_quiet === null) return 1;
    return a.days_quiet - b.days_quiet;
  },
};

export function clientsInView(
  rows: ClientOverviewRow[],
  query: ClientsQuery,
): ClientOverviewRow[] {
  const visible = rows.filter(
    (row) =>
      matchesStatus(row, query.status) &&
      matchesQuiet(row, query.quiet) &&
      matchesSearch(query.query, [row.name, row.email, row.phone]),
  );
  return sortRows(visible, query, COMPARATORS, compareNames);
}
