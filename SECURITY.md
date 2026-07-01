# Security Policy

## Supported versions

Only the latest version in the main branch is supported.

## Safety expectations

This project is a filesystem cleanup utility. It can remove data. Use it carefully.

Recommended safe workflow:

1. Run `--dry-run` first.
2. Export a `--json-report`.
3. Review all matches.
4. Use Trash quarantine before permanent deletion.
5. Keep quarantine folders long enough to support rollback.

## Risky flags

These flags require extra review:

- `--yes`
- `--permanent`
- `--include-system`
- `--allow-protected-delete`
- `--force-short-name`
- `--deep`

Dangerous non-interactive combinations require:

```bash
--risk-ack I_ACCEPT_RISK
```

## Enterprise deployment

For MDM deployment, use policy files rather than ad-hoc regex commands. Start with detection/audit mode:

```bash
./uninstall.sh --policy claude --dry-run --json-report report.json
```

Then move to quarantine remediation:

```bash
./uninstall.sh --policy claude --yes --trash --json-report report.json
```

Avoid `--permanent` unless you have backups, pilot results, and internal approval.

## Reporting vulnerabilities

Open a private security advisory or contact the project maintainer directly. Do not publish destructive bypasses before a fix is available.
