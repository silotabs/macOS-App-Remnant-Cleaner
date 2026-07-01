# Changelog

## 3.0.0

Enterprise implementation release.

- Added `--json-report [file]` for machine-readable audit output.
- Added `--restore <quarantine-dir>` using `manifest.tsv`.
- Added safe key=value policy files with `--policy`, `--policy-dir`, and `--list-policies`.
- Added bundled policies for Claude, Docker, Zoom, and an example template.
- Added `--root` and `--only-root` for scoped scans and CI fixtures.
- Added risk governance: dangerous non-interactive operations require `--risk-ack I_ACCEPT_RISK`.
- Added richer audit metadata: run ID, host, user, policy, flags, matches, actions, skipped paths, and results.
- Added MDM examples for Jamf, Intune, Kandji, and Mosyle.
- Added GitHub Actions CI workflow and fixture smoke test.

## 2.0.2

- Fixed early stop after first match when logging was disabled.
- Made `log_result()` and `add_found()` explicitly return success.

## 2.0.1

- Fixed raw ANSI escape output by using zsh `$'...'` escape strings.
- Fixed usage output showing `usage` instead of the script name.

## 2.0.0

- Added safer defaults.
- Added Trash quarantine mode.
- Added protected path filtering.
- Added de-duplication.
- Added launchd unload before removal.
