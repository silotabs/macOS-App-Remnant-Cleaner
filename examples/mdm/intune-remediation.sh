#!/bin/zsh
# Microsoft Intune remediation example. Uses Trash quarantine by default.

TOOL="/usr/local/company/bin/uninstall.sh"
LOG="/var/log/macos-app-remnant-cleaner-claude.log"
REPORT="/var/tmp/macos-app-remnant-cleaner-claude.json"

"$TOOL" --policy claude --yes --trash --log "$LOG" --json-report "$REPORT"
