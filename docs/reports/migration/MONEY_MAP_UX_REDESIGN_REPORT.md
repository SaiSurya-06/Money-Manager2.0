> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Money Map UX redesign

Track shows the current month's safe-to-spend estimate and a single monthly summary for planned spending, eligible spending and remaining or overspent money. The month controls update the same selection as the other Money Map workflows. The redesigned calendar uses compact spending amounts, distinguishes daily statuses, emphasizes today's cell and gives screen readers the full date, status and amount. The list layout is used at larger text scales. Day details show the allowance, previous rollover, spent amount, remaining amount, carry-forward and associated transactions.

Plan, Track, Review and Adjust remain available. The daily calculator and eligibility rules are shared with existing budget logic. INR values in the monthly summary use Indian grouping.

The screenshots show the actual Track widget rendered using a seeded database in Flutter's Linux widget runner at a 390 × 844 logical viewport. The same INR fixture and host fonts were used on `032b424` and the candidate. The baseline reproduced an 8.4-pixel overflow. The candidate capture completed without an overflow. A second host render passed at 320 × 844 in light mode with 2× text scaling. That fixture reproduced four category-card overflows before the final wrap fix. The Android device sweep and TalkBack remain pending.

- [Before](../../money-map/track-before.png)
- [After](../../money-map/track-after.png)
- [Light theme at 2× text](../../money-map/track-light-large-text.png)

## Failed UAT refinements

The Android screenshots showed a tall overview, duplicate sheet handles and a finalized carry row on a future date. The overview now uses a compact wrapping card with explicit metric labels. The detail sheet uses one handle and separates future projections from recorded spending. A future day omits finalized carry. The supplied images are the manual baseline. The earlier host-rendered screenshots above describe the preceding candidate.

## Build 80 follow-up

The reusable seven-step walkthrough is accessible on initial planning, via Plan and from the planning session. The outlined information control uses a minimum 48 × 48 target, a metric-specific accessibility label, and a scrollable dialog. Help covers income, allocations, spending allowance, rollover, projections, category budgets, and variance in the relevant views. Host tests exercised dark and light modes and a 320 px viewport at 2× text. Android TalkBack and real-device layout verification remain pending. [Guide and captures](../../guides/MONEY_MAP_USER_GUIDE.md)
