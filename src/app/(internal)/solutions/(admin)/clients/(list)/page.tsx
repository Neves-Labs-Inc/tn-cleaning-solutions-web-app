import Link from "next/link";
import { Plus } from "lucide-react";

import ClientsLoadError from "@/components/admin/clients/clients-load-error";
import ClientsOverviewList from "@/components/admin/clients/clients-overview-list";
import { Button } from "@/components/ui/button";
import PageHeader from "@/components/ui/page-header";
import type { SearchParamValue } from "@/lib/admin/list-query";
import {
  clientsInView,
  owedByClient,
  parseClientsQuery,
  type ClientOverviewRow,
} from "@/lib/clients/overview";
import { loadOwedInvoices } from "@/lib/invoices/queries";
import { createClient } from "@/lib/supabase/server";

type ClientsPageProps = {
  searchParams: Promise<Record<string, SearchParamValue>>;
};

type LastVisitFields = Pick<
  ClientOverviewRow,
  "last_visit_date" | "next_visit_date" | "days_quiet"
>;

type ClientRead = Omit<
  ClientOverviewRow,
  "location_count" | "owed_cents" | keyof LastVisitFields
> & {
  client_locations: Array<{ count: number }> | null;
};

const NO_VISIT_DATA: LastVisitFields = {
  last_visit_date: null,
  next_visit_date: null,
  days_quiet: null,
};

function toOverviewRow(
  client: ClientRead,
  owed: Map<string, number> | null,
  visits: Map<string, LastVisitFields> | null,
): ClientOverviewRow {
  const { client_locations: locations, ...rest } = client;
  return {
    ...rest,
    location_count: locations?.[0]?.count ?? 0,
    owed_cents: owed ? (owed.get(client.id) ?? 0) : null,
    // A client the view omits has no visit data; an unloaded view blanks all.
    ...(visits?.get(client.id) ?? NO_VISIT_DATA),
  };
}

export default async function ClientsPage({
  searchParams,
}: ClientsPageProps): Promise<React.ReactNode> {
  const query = parseClientsQuery(await searchParams);
  const db = await createClient();

  const [
    { data: clients, error: clientsError },
    owedInvoices,
    { data: visits, error: visitsError },
  ] = await Promise.all([
      db
        .from("clients")
        .select(
          "id, name, email, phone, is_active, is_archived, client_locations(count)",
        )
        .order("name", { ascending: true }),
      // A balances failure only blanks Owed: the list still renders.
      loadOwedInvoices(db, null).catch((error: unknown) => {
        console.error("Failed to load owed invoices for clients", error);
        return null;
      }),
      // Likewise a visits failure only blanks Last visit.
      db
        .from("client_last_visits")
        .select("client_id, last_visit_date, next_visit_date, days_quiet"),
    ]);

  const owed = owedInvoices ? owedByClient(owedInvoices) : null;
  if (clientsError) console.error('Failed to load clients', clientsError);
  if (visitsError) console.error("Failed to load last visits", visitsError);
  const visitsByClient = visitsError
    ? null
    : new Map(
        (visits ?? []).map(({ client_id: id, ...fields }) => [id, fields]),
      );
  const rows = (clients ?? []).map((client) =>
    toOverviewRow(client, owed, visitsByClient),
  );

  return (
    <div className="space-y-6 lg:space-y-8">
      <PageHeader
        title="Clients"
        description="Manage your client accounts"
        action={
          <Button
            className="w-full sm:w-auto"
            render={<Link href="/solutions/clients/new" />}
            nativeButton={false}
          >
            <Plus aria-hidden="true" data-icon="inline-start" />
            New client
          </Button>
        }
      />
      {clientsError ? (
        <ClientsLoadError
          title="Couldn't load clients"
          description="Something went wrong loading clients. Try again."
        />
      ) : (
        <ClientsOverviewList
          rows={clientsInView(rows, query)}
          hasClients={rows.length > 0}
          query={query}
          isOwedUnavailable={owed === null}
          isLastVisitUnavailable={visitsByClient === null}
        />
      )}
    </div>
  );
}
