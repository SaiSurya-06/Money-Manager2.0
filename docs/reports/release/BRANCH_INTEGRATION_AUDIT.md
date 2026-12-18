> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Branch integration audit

## Fetched refs and ancestry

| Ref | Audited SHA | Commits unique to ref relative to main |
| --- | --- | ---: |
| `origin/main` | `032b424d73d29d96d520ec40110496c9906e13d5` | 0 |
| `origin/fix/production-stabilization` | `5b70bddbfd151b3fc35567ea59d385c48fbf7edc` | 60 |
| Accepted Build 92 | `7bbd5f2835ba558a11bf395f0027b021c042eac8` | 78 |
| `origin/feature/credit-card-billing-cycle` at audit start | `2d2d9d4ce1027847fa945f5a9967c27877c2e2c7` | 79 |

Main is an ancestor of stabilization. Stabilization is an ancestor of Build 92 and its feature branch. Build 92 adds 18 commits after stabilization, including billing, schema 17, backup compatibility, Accounts UI, paint regression and UAT coverage. The feature tip at audit start added only the Build 92 verification report. No commits are missing on the main or stabilization side. The symmetric differences contain no competing side or patch-equivalent duplicate to cherry-pick. Historical updater add/remove commits are already resolved in the accepted tree.

`git merge-tree --write-tree origin/main 7bbd5f2` reported no conflicts and produced `53b011cdf641180657bcd934915e1aaad341d046`, the exact Build 92 tree. The feature-tip simulation also reported no conflicts. Main reports schema 16. The candidate reports schema 17 and uses the tested additive migration. A clean merge doesn’t by itself verify Android data retention.

## Integration plan requiring approval

1. Approve integration of the frozen Build 92 tree and the documentation-only follow-ups. Keep release publication disabled. The current main workflow predates the candidate's explicit publication-variable guard, so avoid its publish dispatch during preparation.
2. Refresh the three remote refs and use `git merge-base --is-ancestor`, `git rev-list --left-right --count` and `git merge-tree --write-tree` again. Review any new divergence. Verify the app, assets, native project, workflows, package lock and test source still match the accepted tree; document any deviation for separate approval.
3. Use one reviewed feature-to-main pull request. The feature branch already includes stabilization; merging or cherry-picking stabilization separately is redundant. Use a history-preserving merge when supported by the repository. Run the existing CI gates on the PR and inspect the resulting tree before approving it.
4. After owner approval and integration, verify the exact main SHA and run the signed-candidate-only workflow with authorized production credentials. Complete native upgrade testing and final signed UAT. Request publication separately.

Main currently reports no branch protection through the GitHub branch API. The release environment permits main through a custom deployment branch rule. No required-reviewer rule was visible in the environment response. The owner should verify these protections and enforce reviewed integration and protected deployment approval before allowing production signing. No main branch change or merge was made.

[Accepted UAT](../uat/BUILD_92_UAT_SIGN_OFF.md) · [Release checklist](RELEASE_READINESS_REPORT.md)
