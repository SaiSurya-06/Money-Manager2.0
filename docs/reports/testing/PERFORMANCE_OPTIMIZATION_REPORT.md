> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Performance optimization

No representative Android device was attached. Cold launch, warm launch, PIN-to-dashboard median and P95, first-time migration, biometric interaction, frame times, memory growth, database latency and network throughput remain unmeasured. The production login report of 15–20 seconds is user-reported.

| Check | Baseline | Candidate | Scope |
| --- | --- | --- | --- |
| Track rendering at 390 logical pixels | 8.4-pixel horizontal RenderFlex overflow | No exception in the seeded capture | Host Flutter renderer |
| Track rendering at 320 logical pixels with 2× text | Four category-card overflows before the final wrap change | No exception after wrapping the category labels and totals | Host Flutter renderer, light theme |
| Analytics orchestration events for the Track capture | 3 calls, with one calculation and two cache hits | 1 calculation | Single seeded capture on each revision. Counts describe that run only. |
| Rollover queries for N budget categories | Up to 2N reads for rollover data | 1 read when any budgets exist | Source comparison. Spending analytics and other queries are outside this count. |
| Host initial guest detection | Existence check followed by full host upload and a second download | Apply the guest response already received by the poll | Source comparison. Regular manual sync still uploads and downloads. |
| SQLite backup and restore | No comparable stopwatch run | 10,000-transaction WAL fixture passed | Host SQLite through sqflite FFI |

Use the same device, datasets, signed/profile builds and connection for both revisions. Record cold and warm launch separately, capture frame and isolate traces at 0, 100, 1,000, 5,000 and 10,000 transactions, and collect repeated measurements for median and P95. Migration and biometric prompt interaction need their own distributions.

## Build 80 follow-up

The debug APK report is manual UAT evidence of lag. Profiling status is **Blocked** pending a representative Android device. No comparative frame, UI/raster, dropped-frame, CPU, memory, query latency or navigation measurements were collected.

| Code path | Build 80 | Candidate |
| --- | --- | --- |
| Repeated scrolling cards | Default 15 px backdrop blur for each card | Default blur removed. Explicit effects remain available on the screens that request them. |
| Track category budgets | Shrink-wrapped nested list | Sliver builds category rows lazily. Category lookup is indexed in memory. |
| Large recurrence projections | Synchronous backfill on the UI isolate | Projection for at least 1,000 ledger rows runs on a worker isolate. Superseded results cannot overwrite a newer load. |
| JSON and CSV encoding | Encoded synchronously after separate reads | One consistent snapshot and off-isolate serialization. |

The internal profile build uses the isolated `com.example.money_manager.profile` package ID and the debug APK's development signer. Use it for the 0, 100, 1,000, 5,000 and 10,000 transaction device matrix with Flutter DevTools and Android frame diagnostics. A production signature is not needed for this profiling build.
