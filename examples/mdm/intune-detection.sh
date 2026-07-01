#!/bin/zsh
# Microsoft Intune custom detection example.
# Exit 1 when remnants exist so a remediation script can run.

TOOL="/usr/local/company/bin/uninstall.sh"
REPORT="/var/tmp/macos-app-remnant-cleaner-claude.json"

"$TOOL" --policy claude --dry-run --quiet --json-report "$REPORT" >/dev/null 2>&1 || exit 1
count=$(/usr/bin/python3 - <<PY 2>/dev/null || echo 1
import json
with open('$REPORT') as f:
    print(json.load(f)['summary']['total_found'])
PY
)

if [[ "$count" == "0" ]]; then
  exit 0
fi
exit 1
