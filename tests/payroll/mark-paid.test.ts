import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  canAddPart,
  describeMarkPaidTarget,
  getBlockerLink,
  markPaidSubmitLabel,
  markPaidSuccessText,
  getMinPaidOn,
  methodError,
  paidOnError,
  paidOnFieldError,
  parsePartAmount,
  partRowErrors,
  payableRuns,
  readMarkPaidRows,
  splitRefusalMessage,
  splitSumLine,
  canConfirmSplit,
  toSplitParts,
  partsToDrafts,
  type MarkPaidRow,
} from "../../src/lib/payroll/mark-paid.ts";
import {
  buildPeriodView,
  type PeriodRun,
} from "../../src/lib/payroll/period-view.ts";
import {
  claimed,
  missingClock,
  noRate,
  NOW,
  OCT_5,
  payrollData,
  run,
  session,
} from "./fixtures.ts";

const PERIOD_END = "2026-10-18";
const TODAY = "2026-10-21";

describe("paidOnError", () => {
  it("accepts today, the period's last day and any day between", () => {
    assert.equal(paidOnError(TODAY, PERIOD_END, TODAY), null);
    assert.equal(paidOnError(PERIOD_END, PERIOD_END, TODAY), null);
    assert.equal(paidOnError("2026-10-20", PERIOD_END, TODAY), null);
  });

  it("refuses a date after today", () => {
    assert.equal(
      paidOnError("2026-10-22", PERIOD_END, TODAY),
      "Paid date can't be in the future.",
    );
  });

  it("refuses a date before the period ends, naming its last day", () => {
    assert.equal(
      paidOnError("2026-10-17", PERIOD_END, TODAY),
      "Paid date can't be before the period ends (Oct 18).",
    );
  });

  it("asks for a date when it's blank or not a calendar day", () => {
    assert.equal(paidOnError("", PERIOD_END, TODAY), "Enter the paid date.");
    assert.equal(
      paidOnError("2026-02-30", PERIOD_END, TODAY),
      "Enter the paid date.",
    );
  });
});

describe("getMinPaidOn", () => {
  it("is the finalized day when the run was finalized before the period ended", () => {
    assert.equal(getMinPaidOn("2026-10-14", PERIOD_END), "2026-10-14");
  });

  it("is the period's last day when finalized on or after it, or never", () => {
    assert.equal(getMinPaidOn("2026-10-18", PERIOD_END), PERIOD_END);
    assert.equal(getMinPaidOn("2026-10-20", PERIOD_END), PERIOD_END);
    assert.equal(getMinPaidOn(null, PERIOD_END), PERIOD_END);
  });
});

describe("paid date for a run finalized early", () => {
  const FINALIZED_ON = "2026-10-14";
  const MESSAGE =
    "Paid date can't be before the run was finalized (Oct 14).";

  it("accepts its finalized day and any day to today", () => {
    assert.equal(paidOnError(FINALIZED_ON, PERIOD_END, TODAY, FINALIZED_ON), null);
    assert.equal(paidOnError("2026-10-16", PERIOD_END, TODAY, FINALIZED_ON), null);
  });

  it("refuses a day before it, naming the finalized day", () => {
    assert.equal(paidOnError("2026-10-13", PERIOD_END, TODAY, FINALIZED_ON), MESSAGE);
  });

  it("checks a bulk submit of that one run against the period end (no finalized day passed)", () => {
    assert.equal(
      paidOnError("2026-10-16", PERIOD_END, TODAY, null),
      "Paid date can't be before the period ends (Oct 18).",
    );
    assert.equal(getMinPaidOn(null, PERIOD_END), PERIOD_END);
  });

  it("keeps the period-end message for a run finalized after the period ended", () => {
    assert.equal(
      paidOnError("2026-10-17", PERIOD_END, TODAY, "2026-10-20"),
      "Paid date can't be before the period ends (Oct 18).",
    );
  });

  it("rewords the server's refusal under Paid on", () => {
    assert.equal(
      paidOnFieldError(
        "The paid date can't be before the day this Pay run was finalized",
        PERIOD_END,
        FINALIZED_ON,
      ),
      MESSAGE,
    );
  });

  it("puts a refused bulk paid date under Paid on", () => {
    const runs = periodRuns();
    const ana = byName(runs, "Ana Costa");
    const feedback = readMarkPaidRows(
      [row("r-ana", "paid_on_before_finalized")],
      [ana],
      PERIOD_END,
      FINALIZED_ON,
    );

    assert.equal(feedback.paidOnError, MESSAGE);
  });
});

describe("methodError", () => {
  it("asks how she was paid while the method is blank or only spaces", () => {
    assert.equal(methodError("", "Carla"), "Enter how you paid Carla.");
    assert.equal(methodError("   ", "Carla"), "Enter how you paid Carla.");
  });

  it("accepts any text", () => {
    assert.equal(methodError("Cheque #104", "Carla"), null);
  });
});

describe("markPaidSubmitLabel", () => {
  it("counts the runs and sums their pay", () => {
    assert.equal(markPaidSubmitLabel(3, 162400), "Mark 3 paid · $1,624.00");
  });

  it("drops the count for a single run", () => {
    assert.equal(markPaidSubmitLabel(1, 81250), "Mark paid · $812.50");
  });

  it("shows a $0 or negative total as it is", () => {
    assert.equal(markPaidSubmitLabel(2, 0), "Mark 2 paid · $0.00");
    assert.equal(markPaidSubmitLabel(1, -1200), "Mark paid · -$12.00");
  });
});

// Ana finalized and clear, Carla finalized with a Missing clock, Maria finalized with a no-rate
// shift, plus Ana's off-cycle draft.
function periodRuns(): PeriodRun[] {
  const ana = run("r-ana", "ana", { status: "finalized" });
  const carla = run("r-carla", "carla", { status: "finalized" });
  const maria = run("r-maria", "maria", { status: "finalized" });
  const anaOffCycle = run("r-ana-off", "ana", { kind: "off_cycle" });
  return buildPeriodView(
    payrollData({
      runs: [ana, carla, maria, anaOffCycle],
      sessions: [
        claimed(session("s1", "ana"), ana),
        claimed(session("s2", "carla"), carla),
        claimed(missingClock("s3", "carla"), carla),
        claimed(noRate("s4", "maria"), maria),
        session("s5", "ana", { scheduled_date: "2026-10-16" }),
      ],
    }),
    OCT_5,
    NOW,
  ).runs;
}

function byName(runs: PeriodRun[], name: string): PeriodRun {
  const found = runs.find((item) => item.cleaner.name === name);
  assert.ok(found, `no run for ${name}`);
  return found;
}

describe("payableRuns", () => {
  it("splits finalized runs into ready and known-blocked, leaving drafts out", () => {
    const { ready, blocked } = payableRuns(periodRuns());

    assert.deepEqual(
      ready.map((item) => item.cleaner.name),
      ["Ana Costa"],
    );
    assert.deepEqual(
      blocked.map((item) => item.cleaner.name),
      ["Carla Mendes", "Maria Silva"],
    );
  });
});

describe("getBlockerLink", () => {
  it("sends a clock problem to Time Sheets", () => {
    const carla = byName(periodRuns(), "Carla Mendes");

    assert.deepEqual(getBlockerLink(carla), {
      label: "Fix on Time Sheets",
      href: "/solutions/time-tracking?cleaner=carla&from=2026-10-08&to=2026-10-08",
    });
  });

  it("sends a missing Pay rate to the Cleaner's pay section", () => {
    const maria = byName(periodRuns(), "Maria Silva");

    assert.deepEqual(getBlockerLink(maria), {
      label: "Add a Pay rate",
      href: "/solutions/employees/maria#pay",
    });
  });

  it("has no link for a run with nothing blocking it", () => {
    assert.equal(getBlockerLink(byName(periodRuns(), "Ana Costa")), null);
  });
});

describe("describeMarkPaidTarget", () => {
  it("counts the runs to be paid and the skipped ones apart, like Confirm", () => {
    const { ready, blocked } = payableRuns(periodRuns());

    assert.equal(
      describeMarkPaidTarget([...ready, ...blocked], "Oct 5–18"),
      "1 run · 2 skipped · Pay period Oct 5–18",
    );
  });

  it("only counts runs when none is skipped", () => {
    const runs = periodRuns();
    const ana = byName(runs, "Ana Costa");
    const readyCarla = { ...byName(runs, "Carla Mendes"), blockedReason: null };

    assert.equal(
      describeMarkPaidTarget([ana, readyCarla], "Oct 5–18"),
      "2 runs · Pay period Oct 5–18",
    );
  });

  it("only counts the skipped runs when every run is blocked", () => {
    const { blocked } = payableRuns(periodRuns());

    assert.equal(
      describeMarkPaidTarget(blocked, "Oct 5–18"),
      "2 skipped · Pay period Oct 5–18",
    );
  });

  it("names the Cleaner for one run, and says when it's off-cycle", () => {
    const ana = byName(periodRuns(), "Ana Costa");

    assert.equal(
      describeMarkPaidTarget([ana], "Oct 5–18"),
      "Ana Costa · Pay period Oct 5–18",
    );
    assert.equal(
      describeMarkPaidTarget([{ ...ana, kind: "off_cycle" }], "Oct 5–18"),
      "Ana Costa · Pay period Oct 5–18 · Off-cycle",
    );
  });
});

describe("markPaidSuccessText", () => {
  it("names the Cleaner when one run was paid", () => {
    const ana = byName(periodRuns(), "Ana Costa");

    assert.equal(markPaidSuccessText([ana]), "Marked Ana paid");
  });

  it("counts the runs when several were paid", () => {
    assert.equal(markPaidSuccessText(periodRuns().slice(0, 3)), "Marked 3 paid");
  });
});

function row(
  payRunId: string,
  code: string,
  detail: unknown = null,
): MarkPaidRow {
  return { payRunId, code, message: null, detail };
}

describe("readMarkPaidRows", () => {
  const runs = periodRuns();
  const ana = byName(runs, "Ana Costa");
  const readyCarla = { ...byName(runs, "Carla Mendes"), blockedReason: null };

  it("lists the paid runs and counts them when every run was paid", () => {
    const feedback = readMarkPaidRows(
      [row("r-ana", "ok"), row("r-carla", "ok")],
      [ana, readyCarla],
      PERIOD_END,
    );

    assert.deepEqual(
      feedback.paidRuns.map((item) => item.runId),
      ["r-ana", "r-carla"],
    );
    assert.equal(feedback.text, "Marked 2 paid");
    assert.equal(feedback.hasUnplacedRefusal, false);
  });

  it("names a run that gained a blocker since the page loaded", () => {
    const feedback = readMarkPaidRows(
      [
        row("r-ana", "ok"),
        row("r-carla", "blocked", {
          open_shift: 0,
          missing_clock: 1,
          no_rate: 0,
        }),
      ],
      [ana, readyCarla],
      PERIOD_END,
    );

    assert.deepEqual(
      feedback.paidRuns.map((item) => item.runId),
      ["r-ana"],
    );
    assert.equal(
      feedback.text,
      "Marked 1 paid · 1 blocked: Carla: 1 Missing clock",
    );
    assert.equal(feedback.hasUnplacedRefusal, true);
  });

  it("puts a refused paid date under Paid on, in the dialog's words", () => {
    const feedback = readMarkPaidRows(
      [
        row("r-ana", "paid_on_before_period_end"),
        row("r-carla", "paid_on_before_period_end"),
      ],
      [ana, readyCarla],
      PERIOD_END,
    );

    assert.equal(
      feedback.paidOnError,
      "Paid date can't be before the period ends (Oct 18).",
    );
    assert.equal(feedback.hasUnplacedRefusal, false);
  });

  it("puts a refused blank method under that run's row", () => {
    const feedback = readMarkPaidRows(
      [row("r-ana", "ok"), row("r-carla", "method_required")],
      [ana, readyCarla],
      PERIOD_END,
    );

    assert.deepEqual(feedback.methodErrors, {
      "r-carla": "Enter how you paid Carla.",
    });
    assert.equal(feedback.paidOnError, null);
    assert.equal(feedback.hasUnplacedRefusal, false);
  });
});

describe("paidOnFieldError", () => {
  it("rewords a refused paid date from Edit payout for the Paid on field", () => {
    assert.equal(
      paidOnFieldError("The paid date can't be in the future", PERIOD_END),
      "Paid date can't be in the future.",
    );
    assert.equal(
      paidOnFieldError(
        "The paid date can't be before the Pay period ends",
        PERIOD_END,
      ),
      "Paid date can't be before the period ends (Oct 18).",
    );
  });

  it("leaves any other refusal to the form alert", () => {
    assert.equal(
      paidOnFieldError("Only a paid Pay run's payout can be edited.", PERIOD_END),
      null,
    );
  });
});

const CASH_200 = { method: "Cash", amount: "200.00" };
const ETRANSFER_340 = { method: "e-Transfer", amount: "340.00" };
const TOTAL_540 = 54000;

describe("parsePartAmount", () => {
  it("reads dollars with up to two decimals as cents", () => {
    assert.equal(parsePartAmount("200"), 20000);
    assert.equal(parsePartAmount(" 200.5 "), 20050);
    assert.equal(parsePartAmount("0.07"), 7);
  });

  it("is null for blank, a sign, a third decimal or text", () => {
    for (const text of ["", " ", "-5", "1.005", "abc", "1,000"]) {
      assert.equal(parsePartAmount(text), null, text);
    }
  });
});

describe("partRowErrors", () => {
  it("has no messages for a clean split", () => {
    assert.deepEqual(partRowErrors([CASH_200, ETRANSFER_340]), [
      { method: null, amount: null },
      { method: null, amount: null },
    ]);
  });

  it("names a blank method by its part number", () => {
    const [, second] = partRowErrors([CASH_200, { method: " ", amount: "5" }]);
    assert.equal(second.method, "Enter a method for part 2.");
  });

  it("flags a later row that repeats an earlier method, ignoring case and spaces", () => {
    const errors = partRowErrors([
      CASH_200,
      { method: "e-Transfer", amount: "1" },
      { method: " cash ", amount: "1" },
    ]);
    assert.equal(errors[0].method, null);
    assert.equal(errors[2].method, "Part 3 repeats part 1's method.");
  });

  it("asks for an amount above $0.00 on zero and negative", () => {
    const errors = partRowErrors([
      { method: "Cash", amount: "0" },
      { method: "e-Transfer", amount: "-3" },
    ]);
    assert.equal(errors[0].amount, "Enter an amount above $0.00.");
    assert.equal(errors[1].amount, "Enter an amount above $0.00.");
  });

  it("asks for a shape like 200.00 on unreadable text and leaves a blank amount to the live line", () => {
    const errors = partRowErrors([
      { method: "Cash", amount: "abc" },
      { method: "e-Transfer", amount: "" },
    ]);
    assert.equal(errors[0].amount, "Enter an amount like 200.00.");
    assert.equal(errors[1].amount, null);
  });
});

describe("splitSumLine", () => {
  it("says how much is left to assign", () => {
    assert.deepEqual(splitSumLine(TOTAL_540, 20000), {
      text: "$340.00 left to assign",
      tone: "muted",
    });
  });

  it("says $0.00 left to assign when the parts add up", () => {
    assert.deepEqual(splitSumLine(TOTAL_540, TOTAL_540), {
      text: "$0.00 left to assign",
      tone: "muted",
    });
  });

  it("says how much is over, in the destructive tone", () => {
    assert.deepEqual(splitSumLine(TOTAL_540, 60000), {
      text: "$60.00 over",
      tone: "destructive",
    });
  });
});

describe("canConfirmSplit", () => {
  it("accepts parts that add up to the total", () => {
    assert.equal(canConfirmSplit([CASH_200, ETRANSFER_340], TOTAL_540), true);
  });

  it("refuses fewer than two parts", () => {
    assert.equal(canConfirmSplit([{ method: "Cash", amount: "540" }], TOTAL_540), false);
  });

  it("refuses a blank method, a duplicate method, a blank or $0 amount", () => {
    const bad = [
      [CASH_200, { method: "", amount: "340" }],
      [CASH_200, { method: "cash", amount: "340" }],
      [CASH_200, { method: "e-Transfer", amount: "" }],
      [{ method: "Cash", amount: "540" }, { method: "e-Transfer", amount: "0" }],
    ];
    for (const parts of bad) {
      assert.equal(canConfirmSplit(parts, TOTAL_540), false);
    }
  });

  it("refuses a sum short or over", () => {
    assert.equal(canConfirmSplit([CASH_200, { method: "e-Transfer", amount: "339.99" }], TOTAL_540), false);
    assert.equal(canConfirmSplit([CASH_200, { method: "e-Transfer", amount: "340.01" }], TOTAL_540), false);
  });
});

describe("toSplitParts and partsToDrafts", () => {
  it("turns the drafts into trimmed methods with cents", () => {
    assert.deepEqual(
      toSplitParts([{ method: " Cash ", amount: "200" }, ETRANSFER_340]),
      [
        { method: "Cash", amountCents: 20000 },
        { method: "e-Transfer", amountCents: 34000 },
      ],
    );
  });

  it("turns a stored split back into drafts", () => {
    assert.deepEqual(
      partsToDrafts([
        { method: "Cash", amount_cents: 20000 },
        { method: "e-Transfer", amount_cents: 34005 },
      ]),
      [
        { method: "Cash", amount: "200.00" },
        { method: "e-Transfer", amount: "340.05" },
      ],
    );
  });
});

describe("splitRefusalMessage", () => {
  it("keeps the four split refusals for the parts area", () => {
    for (const message of [
      "Add at least two parts",
      "Each part needs an amount above $0",
      "Each part needs a different Payout method",
      "The parts must add up to the run's total",
    ]) {
      assert.equal(splitRefusalMessage(message), message);
    }
  });

  it("is null for any other refusal", () => {
    assert.equal(splitRefusalMessage("A Pay run of $0 or less can't be split"), null);
    assert.equal(splitRefusalMessage("Enter the paid date"), null);
  });
});

describe("canAddPart", () => {
  const partsOf = (count: number) =>
    Array.from({ length: count }, () => ({ method: "Cash", amount: "1.00" }));

  it("allows another part at 19", () => {
    assert.equal(canAddPart(partsOf(19)), true);
  });

  it("stops at 20", () => {
    assert.equal(canAddPart(partsOf(20)), false);
  });

  it("stays stopped above 20", () => {
    assert.equal(canAddPart(partsOf(21)), false);
  });
});
