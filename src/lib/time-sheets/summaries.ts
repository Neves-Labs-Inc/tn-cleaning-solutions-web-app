import type { TimeSheetRecord } from "@/types/time-sheet-record";
import { getClockedMinutes } from "../clocked-minutes.ts";
import type { FlagKind, SessionView } from "./session-view.ts";

// Open shifts never count toward minutes: their end isn't known yet. Removed sessions never
// count at all: they stay listed, struck through, but are not hours worked on the crew.

export type CleanerRef = { id: string; full_name: string; isActive: boolean };

export type CleanerSummary = {
  cleaner: CleanerRef;
  sessionCount: number;
  closedMinutes: number;
  // Open plus in progress.
  openCount: number;
  flagCounts: Record<FlagKind, number>;
  flagTotal: number;
};

export type CleanerMonthSummary = {
  count: number;
  totalMinutes: number;
  // Over closed sessions only; null when none is closed.
  averageMinutes: number | null;
};

function summarizeOne(cleaner: CleanerRef, allViews: SessionView[]): CleanerSummary {
  const views = allViews.filter((view) => !view.isRemoved);
  const flags = views.flatMap((view) => view.flags);
  const countFlag = (kind: FlagKind) => flags.filter((flag) => flag === kind).length;

  return {
    cleaner,
    sessionCount: views.length,
    closedMinutes: views.reduce((total, view) => total + (view.clockedMinutes ?? 0), 0),
    openCount: views.filter((view) => view.state === "open" || view.state === "in_progress").length,
    flagCounts: {
      open_shift: countFlag("open_shift"),
      missing_clock: countFlag("missing_clock"),
      odd_duration: countFlag("odd_duration"),
    },
    flagTotal: flags.length,
  };
}

// One row per given Cleaner, including those with no sessions, sorted by name. Views of Cleaners
// not given are left out.
export function summarizeCleaners(views: SessionView[], cleaners: CleanerRef[]): CleanerSummary[] {
  return [...cleaners]
    .sort((a, b) => a.full_name.localeCompare(b.full_name))
    .map((cleaner) =>
      summarizeOne(
        cleaner,
        views.filter((view) => view.cleanerId === cleaner.id),
      ),
    );
}

// Active Cleaners always; an inactive one only when she has a session in the views, removed ones
// included (the Time sheet lists them). `cleaners` is the non-archived roster.
export function selectListedCleaners(cleaners: CleanerRef[], views: SessionView[]): CleanerRef[] {
  const withSessions = new Set(views.map((view) => view.cleanerId));
  return cleaners.filter((cleaner) => cleaner.isActive || withSessions.has(cleaner.id));
}

// Folds case and accents so "barbara" finds "Bárbara".
function foldForSearch(text: string): string {
  return text.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase();
}

// A blank query keeps everyone; matching is a folded substring of the full name, order kept.
export function filterSummariesByName(
  summaries: CleanerSummary[],
  query: string,
): CleanerSummary[] {
  const needle = foldForSearch(query.trim());
  if (!needle) return summaries;

  return summaries.filter((summary) =>
    foldForSearch(summary.cleaner.full_name).includes(needle),
  );
}

// The Cleaner's own month: every listed live session counts, only closed ones add minutes.
export function summarizeCleanerMonth(records: TimeSheetRecord[]): CleanerMonthSummary {
  const liveRecords = records.filter((record) => !record.is_removed);
  const closedMinutes = liveRecords.flatMap((record) =>
    record.clocked_in_at && record.clocked_out_at
      ? [getClockedMinutes(record.clocked_in_at, record.clocked_out_at)]
      : [],
  );
  const totalMinutes = closedMinutes.reduce((total, minutes) => total + minutes, 0);

  return {
    count: liveRecords.length,
    totalMinutes,
    averageMinutes:
      closedMinutes.length === 0 ? null : Math.floor(totalMinutes / closedMinutes.length),
  };
}
