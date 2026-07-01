# Enterprise Deployment Guide

## Recommended lifecycle

1. **Policy authoring**
   - Create a `.policy` file per app/vendor.
   - Prefer bundle IDs and vendor names over short generic names.
   - Avoid `DEEP=true` unless justified.

2. **Detection phase**

   ```bash
   ./uninstall.sh --policy claude --dry-run --json-report /var/tmp/claude-remnants.json
   ```

3. **Pilot remediation**

   ```bash
   ./uninstall.sh --policy claude --yes --trash --json-report /var/tmp/claude-remnants.json
   ```

4. **Rollback window**
   - Keep `~/.Trash/app-remnant-cleaner-*` folders for your defined retention period.
   - Restore with `./uninstall.sh --restore <folder>` when needed.

5. **Permanent deletion**
   - Only after backups, logs, pilot validation, and formal approval.

## SIEM / inventory ingestion

Use `--json-report` and collect:

- `run_id`
- `hostname`
- `user`
- `target`
- `policy.name`
- `summary.total_found`
- `summary.removed_or_trashed`
- `summary.failed`
- `audit_events`

## Change control

Treat policy file changes as code changes:

- peer review
- version control
- CI policy lint
- staged rollout

## Safer default command

```bash
./uninstall.sh --policy <name> --dry-run --json-report /var/tmp/app-remnant-report.json
```

## Safer remediation command

```bash
./uninstall.sh --policy <name> --yes --trash --json-report /var/tmp/app-remnant-report.json
```
