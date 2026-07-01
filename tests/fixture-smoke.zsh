#!/bin/zsh
set -euo pipefail

REPO_ROOT="${0:A:h:h}"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

mkdir -p "$TMP_ROOT/Home/Library/Application Support/Claude" \
         "$TMP_ROOT/Home/Library/Preferences" \
         "$TMP_ROOT/Home/Library/LaunchAgents" \
         "$TMP_ROOT/Applications/Claude.app"

print -r -- 'test' > "$TMP_ROOT/Home/Library/Preferences/com.anthropic.claude.plist"
print -r -- '<plist>claude</plist>' > "$TMP_ROOT/Home/Library/LaunchAgents/com.anthropic.claude.helper.plist"

HOME="$TMP_ROOT/Home" "$REPO_ROOT/uninstall.sh" claude \
  --dry-run \
  --only-root "$TMP_ROOT/Home" \
  --only-root "$TMP_ROOT/Applications" \
  --json-report "$TMP_ROOT/report.json" \
  --quiet

/usr/bin/python3 - <<PY
import json, pathlib
report = json.loads(pathlib.Path('$TMP_ROOT/report.json').read_text())
assert report['summary']['total_found'] >= 2, report
assert report['flags']['dry_run'] is True
print('fixture smoke passed')
PY
