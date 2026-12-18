import Link from 'next/link'
import { addDays, format } from 'date-fns'
import { AlertCircle, AlertTriangle, CalendarX2, CheckCircle2, ChevronRight, FileText, Wallet } from 'lucide-react'

import { createClient } from '@/lib/supabase/server'
import { toBusinessWallClock } from '@/lib/schedule'
import {
    formatDateLabel,
    formatTime,
    assignedEmployeeNames,
    todayAppointmentBadge,
    relationName,
    relationLocation,
    quietClientMeta,
    QUIET_THRESHOLD_DAYS,
} from '@/lib/helpers/dashboard'
import type {
    QuietClientRow,
    TodayAppointmentRow,
    UpcomingAppointmentRow
} from '@/lib/helpers/dashboard'
import { countUnbilledVisits, getReceivablesTotals } from '@/lib/invoices/queries'
import type { ReceivablesTotals } from '@/lib/invoices/view'
import { formatCents } from '@/lib/pricing/money'
import { Card, CardAction, CardHeader, CardTitle } from '@/components/ui/card'
import { Empty, EmptyMedia, EmptyTitle } from '@/components/ui/empty'
import StatusBadge from '@/components/ui/status-badge'
import StatTile from '@/components/ui/stat-tile'
import { Alert, AlertDescription, AlertTitle } from '@/components/ui/alert'
import { buttonVariants } from '@/components/ui/button'
import { cn } from '@/lib/utils'
import { fetchPayPeriodsOverview } from '@/lib/payroll/queries'
import { summarizePeriods } from '@/lib/payroll/period-summary'
import { RECEIVABLES_PATH } from '@/lib/invoices/paths'
import type { BannerLine } from '@/lib/payroll/period-summary'
import PayrollBanner from './payroll-banner'

type ReceivablesSummary = { totals: ReceivablesTotals; unbilledCount: number }
type Db = Awaited<ReturnType<typeof createClient>>

// A failed read returns null so the page shows an error, never a wrong $0.00.
async function loadReceivablesSummary(db: Db): Promise<ReceivablesSummary | null> {
    try {
        const [totals, unbilledCount] = await Promise.all([getReceivablesTotals(db), countUnbilledVisits(db)])
        return { totals, unbilledCount }
    } catch (error) {
        console.error('Dashboard receivables failed to load', error)
        return null
    }
}

const QUIET_CLIENT_LIMIT = 5
const QUIET_CLIENTS_PATH = `/solutions/clients?quiet=${QUIET_THRESHOLD_DAYS}`

// A failed read returns null so the card shows an error; the rest of the dashboard still loads.
async function loadQuietClients(db: Db): Promise<QuietClientRow[] | null> {
    try {
        const { data, error } = await db
            .from('client_last_visits')
            .select('client_id, name, last_visit_date, days_quiet')
            .eq('is_active', true)
            .eq('is_archived', false)
            .gte('days_quiet', QUIET_THRESHOLD_DAYS)
            .order('days_quiet', { ascending: false })
            .order('name', { ascending: true })
            .limit(QUIET_CLIENT_LIMIT)
        if (error) throw error
        // The gte filter drops null days_quiet rows, so the cast only narrows the generated type.
        return data as QuietClientRow[]
    } catch (error) {
        console.error('Dashboard quiet clients failed to load', error)
        return null
    }
}

// A failed read returns null so the banner is simply absent; the rest of the dashboard still loads.
async function loadPayrollBanner(db: Db): Promise<BannerLine[] | null> {
    try {
        const now = new Date()
        return summarizePeriods(await fetchPayPeriodsOverview(db, now), now).bannerLines
    } catch (error) {
        console.error('Dashboard payroll failed to load', error)
        return null
    }
}

export default async function DashboardPage() {
    const supabase = await createClient()

    const now = toBusinessWallClock(new Date())
    const today = format(now, 'yyyy-MM-dd')
    const tomorrowStr = format(addDays(now, 1), 'yyyy-MM-dd')
    const sevenDaysOutStr = format(addDays(now, 7), 'yyyy-MM-dd')

    const [
        todayAppointmentsResult,
        upcomingAppointmentsResult,
        receivables,
        payrollBannerLines,
        quietClients,
    ] = await Promise.all([
        supabase
            .from('appointments')
            .select(`id, scheduled_date, scheduled_start_time, scheduled_end_time, status,
      clients!inner(name), jobs!inner(name),
      client_locations(label, address),
      appointment_employees(employees!inner(full_name))`)
            .eq('scheduled_date', today)
            .neq('status', 'cancelled')
            .eq('is_archived', false)
            // A crew-removed Cleaner's archived assignment is history, not crew; NULL counts as live.
            .not('appointment_employees.is_archived', 'is', true)
            .order('scheduled_start_time'),

        supabase
            .from('appointments')
            .select(`id, scheduled_date, scheduled_start_time, status,
      clients!inner(name), jobs!inner(name)`)
            .gte('scheduled_date', tomorrowStr)
            .lte('scheduled_date', sevenDaysOutStr)
            .neq('status', 'cancelled')
            .eq('is_archived', false)
            .order('scheduled_date')
            .order('scheduled_start_time')
            .limit(8),

        loadReceivablesSummary(supabase),
        loadPayrollBanner(supabase),
        loadQuietClients(supabase),
    ])

    const loadError = todayAppointmentsResult.error ?? upcomingAppointmentsResult.error

    const todayAppointments = (todayAppointmentsResult.data ?? []) as unknown as TodayAppointmentRow[]
    const upcomingAppointments = (upcomingAppointmentsResult.data ?? []) as unknown as UpcomingAppointmentRow[]

    return (
        <div className="space-y-6 sm:space-y-8">
            <section className="rounded-3xl border border-emerald-900/40 bg-linear-to-br from-emerald-950 via-emerald-900 to-neutral-900 px-5 py-6 sm:px-8 sm:py-7 shadow-lg shadow-emerald-950/20">
                <p className="text-2xl sm:text-3xl font-bold tracking-tight text-white">Admin Dashboard</p>
            </section>

            {payrollBannerLines && payrollBannerLines.length > 0 ? <PayrollBanner lines={payrollBannerLines} /> : null}

            {loadError ? (
                <section className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">{loadError.message}</section>
            ) : null}

            {receivables ? (
                <section
                    aria-label="Receivables"
                    className="grid grid-cols-2 gap-3 animate-in fade-in-0 duration-slow sm:gap-4 md:grid-cols-4"
                >
                    <StatTile
                        fitValue
                        href={RECEIVABLES_PATH}
                        label="Outstanding"
                        value={formatCents(receivables.totals.outstandingCents)}
                        caption={receivables.totals.outstandingCents > 0 ? 'Issued invoices' : 'Nothing owed'}
                        icon={<Wallet className="size-5" aria-hidden="true" />}
                    />
                    <StatTile
                        fitValue
                        href={RECEIVABLES_PATH}
                        label="Overdue"
                        value={formatCents(receivables.totals.overdueCents)}
                        caption={receivables.totals.overdueCents > 0 ? 'Past due date' : 'Nothing past due'}
                        icon={<AlertTriangle className="size-5" aria-hidden="true" />}
                    />
                    <StatTile
                        fitValue
                        href={RECEIVABLES_PATH}
                        label="Unbilled"
                        value={String(receivables.unbilledCount)}
                        caption={receivables.unbilledCount > 0 ? 'Appointments not invoiced' : 'All appointments billed'}
                        icon={<CalendarX2 className="size-5" aria-hidden="true" />}
                    />
                    <StatTile
                        fitValue
                        href={RECEIVABLES_PATH}
                        label="Unpaid invoices"
                        value={String(receivables.totals.unpaidCount)}
                        caption={receivables.totals.unpaidCount > 0 ? 'Issued, not paid' : 'All paid up'}
                        icon={<FileText className="size-5" aria-hidden="true" />}
                    />
                </section>
            ) : (
                <section aria-label="Receivables" className="space-y-3">
                    <Alert variant="destructive">
                        <AlertCircle aria-hidden="true" />
                        <AlertTitle>Couldn&apos;t load receivables</AlertTitle>
                        <AlertDescription>Check your connection and try again.</AlertDescription>
                    </Alert>
                    <Link
                        href="/solutions/dashboard"
                        className={cn(buttonVariants({ variant: 'outline' }), 'active:bg-muted active:scale-[0.98]')}
                    >
                        Try again
                    </Link>
                </section>
            )}

            <section>
                <article className="min-w-0 rounded-2xl border border-neutral-200 bg-white shadow-sm shadow-emerald-950/5 flex flex-col">
                    <div className="flex flex-wrap items-center justify-between gap-2 border-b border-neutral-100 px-5 py-4">
                        <h2 className="text-base font-semibold text-neutral-950">Today&apos;s Schedule</h2>
                        <Link href="/solutions/appointments" className="text-sm font-medium text-emerald-700 hover:text-emerald-800 shrink-0">
                            View all appointments
                        </Link>
                    </div>

                    <div className="divide-y divide-neutral-100">
                        {todayAppointments.length === 0 ? (
                            <p className="px-5 py-8 text-sm text-neutral-500">No appointments scheduled for today.</p>
                        ) : (
                            todayAppointments.slice(0, 10).map((appointment) => {
                                const clientName = relationName(appointment.clients)
                                const jobName = relationName(appointment.jobs)
                                const location = relationLocation(appointment.client_locations)
                                const badge = todayAppointmentBadge(appointment, new Date())

                                return (
                                    <Link
                                        key={appointment.id}
                                        href={`/solutions/appointments/${appointment.id}`}
                                        className="block px-5 py-4 transition-colors hover:bg-neutral-50"
                                    >
                                        <div className="flex flex-col gap-2">
                                            <div className="flex items-center justify-between gap-2">
                                                <span className="inline-flex rounded-full border border-emerald-200 bg-emerald-50 px-2 py-0.5 sm:px-2.5 sm:py-1 text-[0.7rem] sm:text-xs font-semibold text-emerald-700 whitespace-nowrap">
                                                    {formatTime(appointment.scheduled_start_time)} - {formatTime(appointment.scheduled_end_time)}
                                                </span>
                                                <StatusBadge tone={badge.tone} icon={badge.icon}>{badge.label}</StatusBadge>
                                            </div>
                                            <div className="min-w-0">
                                                <p className="truncate text-sm font-semibold text-neutral-950">{jobName}</p>
                                                <p className="truncate text-sm text-neutral-600">
                                                    {clientName}
                                                </p>
                                                {location ? (
                                                    <p className="truncate text-xs text-neutral-500 mt-0.5">
                                                        {location.label ? `${location.label} - ` : ''}
                                                        {location.address}
                                                    </p>
                                                ) : null}
                                                <p className="truncate text-xs text-neutral-400 mt-0.5">{assignedEmployeeNames(appointment)}</p>
                                            </div>
                                        </div>
                                    </Link>
                                )
                            })
                        )}
                    </div>
                </article>
            </section>

            <section className="rounded-2xl border border-neutral-200 bg-white shadow-sm shadow-emerald-950/5">
                <div className="border-b border-neutral-100 px-5 py-4">
                    <h2 className="text-base font-semibold text-neutral-950">Upcoming This Week</h2>
                </div>

                <div className="divide-y divide-neutral-100">
                    {upcomingAppointments.length === 0 ? (
                        <p className="px-5 py-8 text-sm text-neutral-500">No upcoming appointments this week.</p>
                    ) : (
                        upcomingAppointments.map((appointment) => (
                            <Link
                                key={appointment.id}
                                href={`/solutions/appointments/${appointment.id}`}
                                className="block px-5 py-4 transition-colors hover:bg-neutral-50"
                            >
                                <div className="flex items-center justify-between gap-2">
                                    <div className="min-w-0 space-y-1">
                                        <p className="truncate text-sm font-semibold text-neutral-950">{relationName(appointment.jobs)}</p>
                                        <p className="truncate text-sm text-neutral-600">{relationName(appointment.clients)}</p>
                                    </div>
                                    <div className="shrink-0 text-right">
                                        <p className="text-sm font-medium text-neutral-800">{formatDateLabel(appointment.scheduled_date)}</p>
                                        <p className="text-xs text-neutral-500">{formatTime(appointment.scheduled_start_time)}</p>
                                    </div>
                                </div>
                            </Link>
                        ))
                    )}
                </div>
            </section>

            <section aria-labelledby="going-quiet-title" className="animate-in fade-in-0 duration-slow">
                <Card className="gap-0 py-0 text-sm shadow-sm">
                    {/* Flex, not CardHeader's grid: its [.border-b]:pb-4 would squeeze the 56px header off-centre. */}
                    <CardHeader className="flex h-14 items-center justify-between border-b border-border px-4 py-0 [.border-b]:pb-0">
                        <CardTitle>
                            <h2 id="going-quiet-title" className="text-base font-semibold text-foreground">Going quiet</h2>
                        </CardTitle>
                        <CardAction className="self-center">
                            <Link
                                href={QUIET_CLIENTS_PATH}
                                className="inline-flex min-h-11 items-center rounded-md text-sm font-medium text-primary transition-colors duration-fast active:opacity-70 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50 md:hover:text-primary/80"
                            >
                                View all
                            </Link>
                        </CardAction>
                    </CardHeader>

                    {quietClients === null ? (
                        <div className="space-y-3 px-4 py-4">
                            <Alert variant="destructive">
                                <AlertCircle aria-hidden="true" />
                                <AlertTitle>Couldn&apos;t load quiet clients</AlertTitle>
                                <AlertDescription>Check your connection and try again.</AlertDescription>
                            </Alert>
                            <Link
                                href="/solutions/dashboard"
                                className={cn(buttonVariants({ variant: 'outline' }), 'min-h-11 active:bg-muted active:scale-[0.98]')}
                            >
                                Try again
                            </Link>
                        </div>
                    ) : quietClients.length === 0 ? (
                        <Empty className="py-8">
                            <EmptyMedia variant="icon">
                                <CheckCircle2 className="size-5 text-muted-foreground" aria-hidden="true" />
                            </EmptyMedia>
                            <EmptyTitle className="text-sm text-muted-foreground">No clients quiet for {QUIET_THRESHOLD_DAYS}+ days.</EmptyTitle>
                        </Empty>
                    ) : (
                        <ul className="divide-y divide-border">
                            {quietClients.map((client, index) => (
                                <li key={client.client_id}>
                                    <Link
                                        href={`/solutions/clients/${client.client_id}`}
                                        style={{ animationDelay: `${index * 40}ms` }}
                                        className="group flex min-h-16 cursor-pointer items-center justify-between gap-3 px-4 py-3 transition-[background-color,box-shadow] [transition-duration:var(--duration-fast)] animate-in fade-in-0 slide-in-from-bottom-1 duration-base active:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring/50 md:hover:ring-1 md:hover:ring-inset md:hover:ring-foreground/20"
                                    >
                                        <div className="min-w-0 flex-1 md:flex md:items-center md:justify-between md:gap-4">
                                            <p className="break-words text-sm font-semibold text-foreground md:min-w-0">{client.name}</p>
                                            <p className="text-sm text-muted-foreground md:shrink-0">{quietClientMeta(client)}</p>
                                        </div>
                                        <ChevronRight
                                            className="size-4 shrink-0 text-muted-foreground transition-transform duration-fast md:group-hover:translate-x-0.5"
                                            aria-hidden="true"
                                        />
                                    </Link>
                                </li>
                            ))}
                        </ul>
                    )}
                </Card>
            </section>
        </div>
    )
}