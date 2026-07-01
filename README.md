# macOS App Remnant Cleaner

A safety-first zsh utility for finding and removing leftover macOS application files after uninstalling an app.

The script scans common user, system, Homebrew, MacPorts, launchd, cache, preference, and application-support locations, shows the matches, and asks what to remove. By default, selected items are moved into a timestamped quarantine folder in `~/.Trash` instead of being permanently deleted.

## Why this exists

macOS apps often leave behind files after dragging an app to the Trash, including:

- `~/Library/Application Support/...`
- `~/Library/Preferences/...`
- `~/Library/Caches/...`
- `~/Library/LaunchAgents/...`
- `/Library/LaunchDaemons/...`
- Homebrew, MacPorts, Nix, and other package-manager locations

This tool helps you find those remnants, review them, quarantine them, and restore them if needed.

## Safety model

The default behavior is intentionally conservative.

- `--dry-run` scans only and deletes nothing.
- Normal delete mode moves selected items to a quarantine folder in `~/.Trash`.
- Every quarantine folder contains `manifest.tsv`, allowing `--restore`.
- Protected system paths are skipped unless `--allow-protected-delete` is passed.
- Dangerous non-interactive operations require `--risk-ack I_ACCEPT_RISK`.
- Permanent deletion requires explicit `--permanent`.
- The script asks for confirmation unless `--yes` is used.

## Installation

```bash
chmod +x uninstall.sh
```

Optional system-wide install:

```bash
sudo install -m 0755 uninstall.sh /usr/local/bin/app-remnant-cleaner
```

## Basic usage

Always preview first:

```bash
./uninstall.sh "claude" --dry-run
```

Interactive cleanup after review:

```bash
./uninstall.sh "claude"
```

At the review prompt, choose:

```text
[y] Select all found items
[i] Review each item individually
[d] Select directories only
[f] Select files only
[N] Cancel
```

## Regex mode

Without `--regex`, your input is treated like a normal app name:

```bash
./uninstall.sh "claude" --dry-run
```

With `--regex`, your input is treated as an extended regular expression:

```bash
./uninstall.sh "claude|anthropic|com\.anthropic|claude-code" --regex --dry-run
```

Use regex when an app has multiple possible names, bundle IDs, helper tools, or vendor names.

## JSON reports

For enterprise inventory, SIEM ingestion, or MDM evidence, write a JSON report:

```bash
./uninstall.sh "claude" --dry-run --json-report claude-report.json
```

The report includes:

- run ID
- hostname
- user
- target
- policy metadata
- flags used
- active roots
- exclude paths
- matched files/directories
- audit events
- final summary

## Text logs

```bash
./uninstall.sh "claude" --dry-run --log cleanup.log
```

You can combine logs and JSON:

```bash
./uninstall.sh "claude" --dry-run --log cleanup.log --json-report cleanup.json
```

## Restore from quarantine

Default cleanup moves selected items into a timestamped folder under `~/.Trash` and writes a manifest.

Preview restore:

```bash
./uninstall.sh --restore ~/.Trash/app-remnant-cleaner-claude-20260701_120000 --dry-run
```

Restore:

```bash
./uninstall.sh --restore ~/.Trash/app-remnant-cleaner-claude-20260701_120000
```

Restore skips any original path that already exists to avoid overwriting new files.

## Enterprise policies

Policy files are safe `key=value` files. They avoid risky ad-hoc regex commands in production.

List bundled policies:

```bash
./uninstall.sh --list-policies
```

Run a policy in audit mode:

```bash
./uninstall.sh --policy claude --dry-run --json-report claude.json
```

Run a policy with Trash quarantine:

```bash
./uninstall.sh --policy claude --yes --trash --log claude.log --json-report claude.json
```

Example policy:

```text
NAME=Claude / Anthropic remnants
DESCRIPTION=Find common Claude, Claude Code, Anthropic, and bundle-id remnants.
TARGET=claude|anthropic|com\.anthropic|claude-code|Claude Code
USE_REGEX=true
MAX_DEPTH=6
DEEP=false
INCLUDE_SYSTEM=false
CONTENT_SCAN=true
DELETE_MODE=trash
EXCLUDE=/opt/homebrew/Cellar
EXCLUDE=/usr/local/Cellar
```

Supported policy keys:

```text
NAME
DESCRIPTION
TARGET
USE_REGEX
MAX_DEPTH
DEEP
INCLUDE_SYSTEM
CONTENT_SCAN
FORCE_SHORT_NAME
DELETE_MODE
EXCLUDE
ROOT
ONLY_ROOT
```

## Scoped roots and CI fixtures

Scan an extra custom root:

```bash
./uninstall.sh "myapp" --root /custom/path --dry-run
```

Scan only specific roots:

```bash
./uninstall.sh "myapp" --only-root /tmp/test-root --dry-run
```

`--only-root` is useful for test fixtures, CI, and tightly scoped enterprise remediations.

## Dangerous operations

Permanent deletion:

```bash
./uninstall.sh "claude" --permanent
```

Non-interactive permanent deletion requires explicit risk acknowledgement:

```bash
./uninstall.sh "claude" --yes --permanent --risk-ack I_ACCEPT_RISK
```

Protected path deletion requires both flags:

```bash
./uninstall.sh "claude" --include-system --allow-protected-delete
```

Non-interactive protected deletion also requires:

```bash
--risk-ack I_ACCEPT_RISK
```

## MDM examples

See `examples/mdm/` for starter scripts:

- Jamf extension attribute
- Jamf remediation
- Microsoft Intune detection
- Microsoft Intune remediation
- Kandji custom script
- Mosyle custom command

Recommended deployment sequence:

1. Deploy `--dry-run --json-report` first.
2. Review reports from a pilot group.
3. Use `--yes --trash`, not `--permanent`, for first remediation.
4. Keep quarantine for a defined retention period.
5. Only use `--permanent` after policy review and backups.

## GitHub CI

This repository includes a GitHub Actions workflow that runs on macOS:

- `zsh -n uninstall.sh`
- policy listing
- fixture smoke test

It also includes an Ubuntu docs/policy lint job.

## Important limitations

This tool cannot know with perfect certainty whether every match belongs to the app you intend to remove. Always review matches carefully, especially when using regex, short names, `--deep`, `--include-system`, or `--permanent`.

For high-risk apps, prefer policy files and pilot deployment instead of direct regex use.
