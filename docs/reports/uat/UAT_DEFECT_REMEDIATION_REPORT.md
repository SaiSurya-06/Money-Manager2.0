> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Failed UAT remediation

## Manual evidence supplied on December 1, 2026

| Screenshot | Observation |
| --- | --- |
| Settings | A SQLite export attempt displayed the generic storage-and-retry message. The message identifies a caught operation failure. It does not identify storage as its cause. |
| December Money Map | Planned income ₹20,000, monthly spending budget ₹11,000, zero eligible spending, and the previous Safe to Spend card showed ₹0.11. |
| December 12 detail | A future date showed ₹354.84, a finalized carry-forward row and two handles. |

The screenshots contain no package version, signing fingerprint, Git SHA, device API level, destination, or SQLite engine version. The topic and labels match code in the stabilization branch. The exact installed artifact remains unverified. Development started from the latest remote `fix/production-stabilization` at `16a491f`.

## Current status

- **BUG-006 — Reopened.** Snapshot and platform handoff stages report separate failures. An orphaned category fixture reproduced the previous validation gate and now passes on the copy. An irrecoverable account reference still blocks export. The actual Android exception and physical Save, Share and Drive acceptance are uncollected, so this issue stays open.
- **BUG-004-A — Fixed — Awaiting Verification.** The daily calculator already started each month at zero. The prior model still exposed terminal carry, dropped expenses entered for future dates from the monthly total, and could project stale planning fields while changing months. The candidate keeps signed carry inside the month, clears stale state and reports historical variance separately.
- **BUG-004-B — Fixed — Awaiting Verification.** The previous card displayed an analytics estimate based on money left, essentials and remaining days. The replacement reads today's remaining allowance from the same calculation as the calendar. For the UAT December 1 fixture, an ₹11,000 budget and zero spending gives ₹354.84 available that day.
- **Signing — Blocked.** Existing production signing incompatibility remains a separate issue.

See the [verification matrix](../testing/REGRESSION_TEST_REPORT.md), [export report](../migration/DATABASE_EXPORT_RESTORE_REPORT.md) and [month rules](../../business-rules/MONTHLY_BUDGET_BUSINESS_RULES.md).

## Build 80 release-owner feedback

The release owner reported that the prior functional fixes worked on MoneyManager-debug-80, revision `927ac7f`, and identified lag and an export-related balance change. The feedback did not identify the export format, account types or before/after balances. Record new BUG-007 separately from the earlier export failure.

- **BUG-007 — Fixed — Awaiting Verification.** Export initialization is isolated. Exact host reconciliation passed. Diagnosis and acceptance on the affected Android device remain pending.
- **BUG-002 — In Progress.** Reduced known widget and isolate costs. The Android performance matrix remains blocked.
- **UX-001 and UX-002 — Fixed — Awaiting Verification.** Host widget tests and captures are available. Device accessibility and acceptance remain pending.
- **Production signing — Blocked.** Prior signing incompatibility is unaffected.

## Production stabilization follow-up

The owner manually verified profile build 83, commit `295dd70`, and reported all other tested workflows working. BUG-003 was reopened after a guest failed initial sync and the host reported corrupt or incomplete data. BUG-005 remains blocked on real compatible signing and update UAT. See [partner investigation](../incident/PARTNER_SYNC_ROOT_CAUSE_ANALYSIS.md) and release readiness.

## Build 86 follow-up

- **BUG-003 — Reopened.** The original Android request is untraced. The authorized deployment passed capability and a synthetic two-slot exchange. New host preflight and stage-specific messages await Android verification.
- **BUG-005 — Blocked.** Actual Profile APKs 83 and 86 are incompatible. Dedicated internal signing and monotonic versioning are configured. Signing provision and real upgrade reconciliation remain pending.
- **CR-001 — Implemented.** Settings and Android no longer include the custom update flow. Android installation remains the standard path for compatible downloaded APKs.
