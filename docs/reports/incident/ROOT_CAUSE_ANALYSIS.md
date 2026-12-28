> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Root cause analysis

| Issue | Evidence | Candidate change | Status |
| --- | --- | --- | --- |
| BUG-001 | Build 63 awaited notification initialization and scheduled reminders before its first frame, then started PDF catch-up during startup. Profile bootstrap also serialized two independent lookups. These delays are visible in source. The contribution of each to the reported 15–20 seconds was not measured. | Render the first frame before scheduling reminders, run PDF catch-up after authentication, overlap independent lookups and share the in-flight lookup. PIN verification, legacy verifier upgrades, and per-profile lockout remain enforced. | Fixed — Awaiting Verification |
| BUG-002 | Money Map starts analytics on whole provider updates. A seeded render produced three orchestration calls before the change, including two cache hits after the snapshot reads. Rollover loading also queried both transactions and the budget per category. Other reported freezes remain under investigation. | Subscribe to the underlying data, coalesce pending analytics refreshes, and group the month's eligible transactions once for rollovers. | In Progress |
| BUG-003 | The host poll rejected a leading apostrophe that the downloader accepted. An absent or failed download could still advance the successful sync timestamp. Legacy final-chunk handling accepted a partial receipt. The original production incident was not reproduced against its backend. | Use a common response parser, apply the guest snapshot from the host poll directly, require evidence of legacy upload assembly, and advance the timestamp only after partner data is authenticated and applied on the bilateral path. | Fixed — Awaiting Verification |
| BUG-004 | The original Track widget overflowed at 390 logical pixels in a seeded Flutter render. The calendar could also show different-month allowances because it used a private month selector alongside shared budget state. | Use the shared month, expose planned, eligible and remaining spending, simplify the calendar, and provide a list layout and day details. | Fixed — Awaiting Verification |
| BUG-005 | The actual published APKs have different signing certificates with no verified v3 or v3.1 signature. They share the production application ID and the version code increased. | Verify candidate identity and version code in CI and support signed internal builds without publishing. Current evidence provides no secure Build 28 in-place path. | Blocked |
| BUG-006 | Checkpoint results could be ignored and the active file was copied outside a SQLite snapshot or exclusive transaction. The pre-wipe Android picker path also treated a document-provider result as a path and attempted a second write. The exact original on-device export error remains uncollected. | Validate a standalone snapshot before handing it off, route Android Save File through the document picker once, and reuse the validated snapshot for sharing, Drive and the pre-wipe export. | Fixed — Awaiting Verification |

See [the baseline](../release/PRODUCTION_STABILIZATION_BASELINE.md) for repro steps and release readiness for remaining gates.

## Failed Android UAT follow-up

BUG-006 and BUG-004 were reopened after the supplied screenshots. The generic export toast swallowed the underlying error. Locally, a legacy missing category was sufficient to reject export, but the device failure stage remains unknown. SQLite and Android handoff changes are documented in the [export report](../migration/DATABASE_EXPORT_RESTORE_REPORT.md).

BUG-004-A also exposed a planning-load race and future-date values that looked finalized. BUG-004-B showed an analytics heuristic under the Safe to Spend label. The UI now reads definitions shared with the calendar. See [manual evidence and implementation status](../uat/UAT_DEFECT_REMEDIATION_REPORT.md).

## Build 80 UAT follow-up

**BUG-007** remains open for verification. Build 80's export helpers called the normal database getter. A cold call could initiate schema migration. Older migrations reconcile and persist balances and opening balances. The same cold fixture exported from Build 80 changed schema version 15 to 16. The candidate preserved version 15. This is a verified source-code coupling. The Android export format, changed account and amounts, and the cause of the original phone observation are unconfirmed. Source review found no explicit Settings export call to the restore, reconciliation, provider invalidation or recurrence paths. Ledger provider loads can post due recurring transactions as a separate operation.

**BUG-002** remains in progress. The project rendered default backdrop filters throughout scrolling card layouts, Track eagerly laid out category rows, and large recurrence projections ran synchronously. The candidate removes these avoidable costs. Attribution of the complete debug-build lag requires profiles on Android.
