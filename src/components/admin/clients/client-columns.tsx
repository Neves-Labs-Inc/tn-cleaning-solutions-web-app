import type { ListColumn } from "@/components/admin/list-page/responsive-list";
import StatusBadge, {
  activeStateBadge,
  ARCHIVED_BADGE,
  type StatusBadgeSpec,
} from "@/components/ui/status-badge";
import type { ClientOverviewRow, ClientSortKey } from "@/lib/clients/overview";
import { lastVisitLabel, pluralDays } from "@/lib/clients/last-visit-label";
import { formatDateOnly } from "@/lib/invoices/view";
import { formatCents } from "@/lib/pricing/money";
import { cn } from "@/lib/utils";

// Archived wins: an archived client's Active flag no longer matters.
function clientStatusBadge(row: ClientOverviewRow): StatusBadgeSpec {
  return row.is_archived ? ARCHIVED_BADGE : activeStateBadge(row.is_active);
}

function ClientStatusBadge({ row }: { row: ClientOverviewRow }): React.ReactNode {
  const badge = clientStatusBadge(row);
  return (
    <StatusBadge tone={badge.tone} icon={badge.icon}>
      {badge.label}
    </StatusBadge>
  );
}

function OwedValue({
  cents,
  className,
}: {
  cents: number | null;
  className?: string;
}): React.ReactNode {
  if (cents === null) {
    return (
      <span className={cn("text-muted-foreground", className)}>
        <span aria-hidden="true">—</span>
        <span className="sr-only">Balance unavailable</span>
      </span>
    );
  }

  // Weight, not colour, makes debtors stand out.
  return (
    <span
      className={cn(
        "tabular-nums",
        cents > 0
          ? "font-semibold text-foreground"
          : "font-normal text-muted-foreground",
        className,
      )}
    >
      {formatCents(cents)}
    </span>
  );
}

function LastVisitValue({
  row,
  isUnavailable,
  className,
}: {
  row: ClientOverviewRow;
  isUnavailable: boolean;
  className?: string;
}): React.ReactNode {
  if (isUnavailable) {
    return (
      <span className={cn("text-muted-foreground", className)}>
        <span aria-hidden="true">—</span>
        <span className="sr-only">Last visit unavailable</span>
      </span>
    );
  }

  const label = lastVisitLabel(row);
  // The day count reads as secondary to the date.
  if (label.kind === "ago" && row.last_visit_date && row.days_quiet !== null) {
    return (
      <span className={cn("tabular-nums text-foreground", className)}>
        {formatDateOnly(row.last_visit_date)} ·{" "}
        <span className="text-muted-foreground">
          {pluralDays(row.days_quiet)} ago
        </span>
      </span>
    );
  }

  return (
    <span
      className={cn(
        "tabular-nums",
        label.kind === "none" ? "text-muted-foreground" : "text-foreground",
        className,
      )}
    >
      {label.text}
    </span>
  );
}

function Missing(): React.ReactNode {
  return <span className="text-muted-foreground">—</span>;
}

function locationLabel(count: number): string {
  return `${count} ${count === 1 ? "location" : "locations"}`;
}

export function renderClientCard(
  row: ClientOverviewRow,
  isLastVisitUnavailable: boolean,
): React.ReactNode {
  const contact = row.email ?? row.phone;

  return (
    <>
      <div className="flex items-start justify-between gap-3">
        <p className="min-w-0 text-base font-semibold break-words">
          {row.name}
        </p>
        <OwedValue cents={row.owed_cents} className="shrink-0" />
      </div>
      {contact ? (
        <p className="truncate text-sm text-muted-foreground">{contact}</p>
      ) : null}
      <p className="text-sm">
        <LastVisitValue row={row} isUnavailable={isLastVisitUnavailable} />
      </p>
      <div className="mt-2 flex flex-wrap items-center gap-1.5">
        <ClientStatusBadge row={row} />
        <span className="text-xs text-muted-foreground">
          · {locationLabel(row.location_count)}
        </span>
      </div>
    </>
  );
}

export function clientColumns(
  isLastVisitUnavailable: boolean,
): ListColumn<ClientOverviewRow, ClientSortKey>[] {
  return [

    {
      id: "client",
      header: "Client",
      sortKey: "name",
      isRowLink: true,
      // The table cell doesn't wrap, so a long name would widen the table.
      cell: (row) => (
        <span className="inline-block max-w-44 truncate align-middle" title={row.name}>
          {row.name}
        </span>
      ),
    },
    {
      id: "email",
      header: "Email",
      cell: (row) =>
        row.email ? (
          <span className="block max-w-36 truncate">{row.email}</span>
        ) : (
          <Missing />
        ),
    },
    {
      id: "phone",
      header: "Phone",
      className: "whitespace-nowrap tabular-nums",
      cell: (row) => row.phone ?? <Missing />,
    },
    {
      id: "locations",
      header: "Locations",
      sortKey: "locations",
      align: "end",
      cell: (row) => row.location_count,
    },
    {
      id: "last-visit",
      header: "Last visit",
      sortKey: "quiet",
      className: "whitespace-nowrap",
      cell: (row) => (
        <LastVisitValue row={row} isUnavailable={isLastVisitUnavailable} />
      ),
    },
    {
      id: "status",
      header: "Status",
      cell: (row) => <ClientStatusBadge row={row} />,
    },
    {
      id: "owed",
      header: "Owed",
      sortKey: "owed",
      align: "end",
      cell: (row) => <OwedValue cents={row.owed_cents} />,
    },
  ];
}
