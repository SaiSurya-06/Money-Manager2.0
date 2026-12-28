> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Android Manual UAT Checklist — Financial Correctness Candidate

Install **over** the current production build (do not uninstall). Record PASS / FAIL / BLOCKED / NOT TESTED.

## Before upgrading (on the production build)
1. Note net worth, each account balance, total transaction count (Settings → export CSV is fine).
2. Create: one category "UAT Shop" with 3 expense transactions; one HDFC→SBI transfer of ₹5,000; one Money Map budget; spend ₹1,800 today on a ₹15,000 budget month.
3. Note which category the ₹5,000 transfer shows in the Ledger (expected on old build: Other/Food).

## After installing the candidate APK
4. App starts, PIN/biometric works, profiles unchanged. ☐
5. Net worth, every account balance, transaction count identical to step 1. ☐
6. Ledger: the ₹5,000 transfer now shows **Transfer** (swap icon), still HDFC ➔ SBI, same date/amount/note. ☐
7. Create a new transfer and edit an existing one → still "Transfer", balances move correctly. ☐
8. Manage Categories → swipe "UAT Shop": dialog shows "3 transactions totaling ₹…"; choose **Cancel** → nothing changes. ☐
9. Swipe again → **Archive** (default): category disappears from Ledger pickers, the 3 transactions keep "UAT Shop"; toggle "Show archived" → **Restore** works. ☐
10. Swipe → **Move to Uncategorized**: transactions show "Uncategorized"; balances unchanged; "Uncategorized" and "Transfer" are not offered when adding a new transaction. ☐
11. Swipe a category → **Move to another category** of the opposite type is refused with a message; same type succeeds. ☐
12. Money Map calendar: today shows **₹1.8K** (not 1.8T); a day with ₹1,300 shows ₹1.3K; tap day → exact amount. ☐
13. Money Map overview: "Budget recovery in 3 days", overspent ₹1,300, expected balance ₹200 on day 4, info icon opens explanation; disappears after deleting the ₹1,800 transaction. ☐
14. Light and dark theme for steps 12–13 at default and large font. ☐
15. JSON backup → restore: data intact; transfers remain "Transfer". CSV export unchanged balances. ☐
16. Partner Sharing host→guest and guest→host sync completes. ☐
17. Restart app → repeat step 5. ☐

Any FAIL stops the release; attach screenshots and the Settings → Diagnostics export.
