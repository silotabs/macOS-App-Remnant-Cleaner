#!/bin/zsh
# Jamf Extension Attribute example: count Claude remnants without deleting.
# Place uninstall.sh somewhere trusted such as /usr/local/company/bin/uninstall.sh.

TOOL="/usr/local/company/bin/uninstall.sh"
REPORT="/var/tmp/macos-app-remnant-cleaner-claude.json"

if [[ ! -x "$TOOL" ]]; then
  echo "<result>tool_missing</result>"
  exit 0
fi

"$TOOL" --policy claude --dry-run --quiet --json-report "$REPORT" >/dev/null 2>&1
count=$(/usr/bin/python3 - <<PY 2>/dev/null || echo unknown
import json
with open('$REPORT') as f:
    print(json.load(f)['summary']['total_found'])
PY
)

echo "<result>${count}</result>"
