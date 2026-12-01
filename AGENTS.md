# Working on Talker

Talker is a local-first Android and Windows expense tracker. The Android client is in `mobile/`, the Python desktop service is in `desktop/`, and the shared milestone list is in `TASKS.md`.

- Read `TASKS.md`, `PROGRESS.md` and `DECISIONS.md` before picking up work. Identify the task and branch before changing code. Pull current `main` before starting on either machine.
- Use one short-lived branch per task. Open a pull request targeting `main` with the commands run, results, and any device or environment gaps. Merge after review and passing checks. Pull `main` on the other machine before resuming.
- Update `TASKS.md` when scope, status or ownership changes. Record verified outcomes and blockers in `PROGRESS.md`. Use `DECISIONS.md` for implementation choices and reasons.
- When either machine finishes a task, publish the result, tests and any blockers in the shared repository, then notify the other machine. Whoever receives the update checks the open pull requests and assigns the highest-priority ready task from TASKS.md to the machine that finished. Apply this in both directions. Record the assignee and branch in TASKS.md so work can start without waiting for the owner to relay it.
- After a task is complete, check the shared repository for the peer handoff. If the peer is still working, check the handoff, desktop branches and pull request messages every 30 minutes for up to two hours during the active session. Repeat after completing a newly assigned task.
- Use synthetic fixtures. Keep real financial records, receipts, SMS, exports, credentials, key material, personal files and the original local handoff out of Git, pull requests and logs. Review staged files before committing and keep local state in ignored directories.
- Filter device diagnostics to Talker controls and known synthetic test files, especially when using Android's system document picker.
- Verify Python with `python -m unittest discover -s tests -v`. For mobile changes use `flutter analyze` and `flutter test` in `mobile/`. Record emulator and physical-device results separately.
- Keep the desktop listener on loopback for development. Real device pairing, sensitive Android permissions, external data sources, and production deployment require coordination with the project owner.
