import {
  BlockedBadge,
  RunStatusBadge,
  SpecBadge,
} from "@/components/admin/payroll/payroll-badges";
import { PAID_EARLY_BADGE } from "@/components/ui/status-badge-tones";
import type { PeriodRun } from "@/lib/payroll/period-view";

type RunStatusBadgesProps = {
  run: PeriodRun;
};

// Status (+ Off-cycle), Paid early for a run paid before its period ended, then Blocked while something stops the run's next step.
export default function RunStatusBadges({
  run,
}: RunStatusBadgesProps): React.ReactNode {
  return (
    <>
      <RunStatusBadge status={run.status} kind={run.kind} />
      {run.isPaidEarly ? <SpecBadge spec={PAID_EARLY_BADGE} /> : null}
      {run.blockedReason === null ? null : <BlockedBadge />}
    </>
  );
}
