# Desktop backend release review

## Candidate and ancestry

On 2 December 2026, the release review started from PR #32 at `ab9c1f21d7a2f52abb50c35587f4287fa15c9af8` and compared it with `origin/main` at `149bd8bbe1c6a03622e658a3cca1b98854694cfe`. Main was the merge base. It was zero commits ahead and the candidate was 32 commits ahead. A merge preview produced the same tree as PR #32, `41522451a4088299aba1bfde8b989ec1922cae8c`. This review branch adds notes and a rollback smoke to that candidate.

| Included PR | Head | Scope |
| --- | --- | --- |
| #5 | `f0df771` | Expense ledger and v1 checkpoints |
| #7 | `7510e48` | Cash-flow v2, income sources, assets |
| #9 | `4c41278` | Receipt approval and canonical links |
| #12 | `51540ac` | Resumable archive and verified restore |
| #16 | `6a14784` | Synthetic bank parsing |
| #19 | `0bd3d3c` | Category decisions, undo and feed updates |
| #21 | `f57557b` | CSV, JSON, and XLSX exports |
| #23 | `8424c27` | Combined service and smoke, schema-5 baseline |
| #24 | `107061e` | Synthetic bank alert review |
| #25 | `44edee8` | Refund, reversal, and transfer reconciliation |
| #28 | `fb6d358` | Owner-managed source enrollment and revocation |
| #30 | `ee569a7` | Combined bank upgrade, through schema 8 |
| #32 | `ab9c1f2` | Windows CI for the upgrade smoke |

All open desktop backend implementation heads in the review are ancestors of PR #32. The open scope and verification branches, including #1–#4, are separate documentation. The open Android PRs, including #34–#36, stay separate for laptop review and verification. [PR #30](https://github.com/mostafaads/Talker/pull/30), [PR #32](https://github.com/mostafaads/Talker/pull/32), [coordination PR #4](https://github.com/mostafaads/Talker/pull/4).

## Proposed review and merge order

1. Review the component contracts and migrations in dependency order. Start with the v1 ledger and cash flow (#5, #7), then category decisions and evidence/exports (#19, #9, #12, #16, #21). Review the bank write path in #24, #25, and #28, then review the combined wiring in #23 and #30 and the CI addition in #32.
2. Refresh main and repeat the ancestry and merge preview for the final reviewed head. Prefer a single merge commit from the reviewed combined release head against main so the integrated history is retained. Keep the component pull requests open during review. If branch policy requires squash, agree on one combined squash and track its included component heads in the release notes before closing them.
3. Review the scope and verification notes and the Android PRs separately. Before landing Android changes, check their dependency and advertised API behavior against the reviewed backend and run the applicable device tests.

Before approval, compare the current refs again. The tested PR #32 checks passed on Windows and Ubuntu. The review branch's hosted checks run the expanded rollback smoke. [PR #32 Actions run](https://github.com/mostafaads/Talker/actions/runs/46776281965).

## Windows startup, upgrade and rollback

Run from the review branch with PowerShell 7.2 or later and the baseline and candidate commits available locally.

```powershell
git fetch origin
git merge-base origin/main origin/feature/desktop-bank-ci
git merge-tree --write-tree origin/main origin/feature/desktop-bank-ci
python -m pip install -r requirements.txt
python -m unittest discover -s tests -v
./tools/smoke_bank_upgrade_windows.ps1
```

The smoke starts the pinned old executable `8424c27` on loopback with a fresh synthetic ledger, receipts database and archive database. It takes SQLite backups of all three before upgrading a separate copy to schema 8. The old v1 feed, the v2 checkpoint, receipt evidence, and archive bytes survive. With enrollment enabled, it tests local approval, one refund despite replay, revocation after restart and retained export evidence. The old executable rejects the upgraded database. The smoke restores the three pre-upgrade backups into a third directory and starts the old executable against that restored copy. It compares both feeds, the export and original archive bytes with the baseline.

If an approved deployment needs rollback, stop writers and keep the post-upgrade databases as a separate recovery set. Start the pinned old version against a fresh directory restored from the complete pre-upgrade backup set. Preserve any confirmed data written after the backup for forward recovery with the newer version. Startup and certificate setup are documented in the [combined service runbook](DESKTOP_INTEGRATION.md).

## Compatibility and release gates

- The v1 feed stays expense-only. The migration smoke covers the schema-5 combined database and the Python suite covers legacy event and checkpoint behavior. The old executable requires the restored backup after schema 8 is written.
- The ledger, receipt store and archive each use separate database files. Keep all three in the same backup set. Bank enrollment stays off unless explicitly enabled. Real provider capture needs its own approval and verification.
- The laptop owns Android and S9 coverage. A real Wi-Fi-to-cellular transition still needs a phone with active service and a phone-reachable test origin. The Windows rehearsal used synthetic data over loopback.
