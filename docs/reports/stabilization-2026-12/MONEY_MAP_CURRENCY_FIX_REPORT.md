> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# BUG-002 — Money Map Currency Fix Report

Commit: `ec418e7`

## Root cause
`daily_spending_calendar.dart` used `NumberFormat.compactCurrency(locale: 'en_IN', ...)`. ICU's
`en_IN` compact pattern spells thousands as **T** (Indian "thousand"), so ₹1,300 rendered `₹1.3T`.
Stored values were correct; only the display was wrong.

## Fix
`CurrencyFormatter.formatCompactMinorUnits(int minorUnits, String currencyCode)` — a shared utility
working purely on integer minor units:

- INR: `K` (10³), `L` (10⁵), `Cr` (10⁷); other currencies `K`/`M`/`B`.
- Half-up rounding to one decimal; trailing `.0` removed; sign preserved; `-₹0` never produced.
- Promotion at boundaries: 99,950 → `₹1L` (never `100K`), 99,99,500 → `₹1Cr`.
- Calendar cells wrap the text in `Semantics(label: 'Spent ₹1,300.00')` so accessibility exposes the full amount; the day detail sheet already shows exact amounts.
- Nothing else in the app changed formatting; no global "T→K" replacement.

## Verification
| Case | Expected | Result |
|---|---|---|
| ₹0 / ₹50 / ₹999 | ₹0 / ₹50 / ₹999 | PASS (dart run) |
| ₹1,000 / ₹1,300 / ₹1,500 | ₹1K / ₹1.3K / ₹1.5K | PASS |
| ₹10,000 / ₹25,000 | ₹10K / ₹25K | PASS |
| ₹1,00,000 / ₹1,50,000 / ₹10,00,000 | ₹1L / ₹1.5L / ₹10L | PASS |
| ₹1,00,00,000 | ₹1Cr | PASS |
| -₹1,300 | -₹1.3K | PASS |
| ₹999.50 / ₹999.40 | ₹1K / ₹999 | PASS |
| ₹99,950 | ₹1L | PASS |
| USD 1,300 / 2,500,000 | $1.3K / $2.5M | PASS |

Unit tests: `test/unit/compact_currency_test.dart` (runs in CI; locally BLOCKED by Application Control).
Widget layout for 320 px / 200 % text is covered by the existing `money_map_overview_test.dart`; the
calendar cell text keeps `maxLines: 1` + ellipsis so narrower strings cannot regress layout.
