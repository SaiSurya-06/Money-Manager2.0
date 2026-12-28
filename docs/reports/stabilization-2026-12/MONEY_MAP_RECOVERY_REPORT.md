> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# MM-001 — Money Map Budget Recovery Report

Commit: `064af62`

## Calculation
`BudgetRecoveryProjection.project(DailyBudgetMonthSummary)` in `lib/core/analytics/budget_recovery.dart`.

- Input is the existing `DailySpendingCalculator` output, so allocations (including the paise
  remainder spread over the first days) are identical to the calendar — no competing engine.
- Starting point: today's `remainingMinor` (`available − spent`). Returns `null` unless it is **< 0**
  and a budget is set and the month is current/past.
- Walk forward day by day adding each future day's `baseAllowanceMinor`; recovery is the first day
  where the projected balance is **> 0** (exactly zero is not spendable). For a constant allocation
  this equals `floor(|deficit| / daily) + 1`.
- Stops at month end: if never positive, `recoversThisMonth == false` and the UI shows
  *"Budget will not recover within this month at the current allocation."* No deficit is carried
  into the next month (consistent with the monthly-independence rule).
- Integer minor units throughout; zero daily allocation days are skipped (no divide-by-zero).
- Pure function — never writes to the database.

### Worked example
Budget ₹15,000 over 30 days → ₹500/day. Day 1 spend ₹1,800 → balance −₹1,300.
Day 2: −800, Day 3: −300, Day 4: **+200** → "Budget recovery in 3 days", expected ₹200 on 4 Jun.
Deficit ₹1,000 → day 3 = 0 (not recovery), day 4 = +500 → 3 days.

## UI
`BudgetRecoveryIndicator` is a compact card inserted into `MoneyMapOverview` directly below the hero
"Safe to Spend Today" card, only while that balance is negative. Shows overspent amount, days, date,
expected balance, "Assumes no additional spending." and an info icon with an explanatory dialog.
Uses theme `errorContainer`/`error` colours (light and dark), existing typography; no modal on load.
It rebuilds with the same provider that drives the overview, so transaction/budget edits update it
immediately with no extra queries.

## Edge cases covered by tests (`test/unit/budget_recovery_test.dart`)
zero balance, positive balance, disabled budget, future month, deficit too large, last day of month,
excluded transactions, leap-year February (29 allocations), paise-remainder variable allocations,
monthly independence (May deficit not projected from June).
Widget test: `test/widget/budget_recovery_indicator_test.dart` (light/dark, 320 px, info dialog,
hidden at zero/positive, no-recovery message).

Local verification: `dart run` script 9/9 PASS; Flutter tests run in CI (locally BLOCKED).
