#!/bin/zsh
# ╔══════════════════════════════════════════════════════════════╗
# ║  macOS App Remnant Cleaner                                  ║
# ║  Enterprise-oriented app-remnant discovery + safe cleanup    ║
# ╚══════════════════════════════════════════════════════════════╝

emulate -R zsh
set -euo pipefail
setopt NULL_GLOB NO_NOMATCH

VERSION="3.0.0"
SCRIPT_NAME="${0:t}"
SCRIPT_DIR="${0:A:h}"
STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$$"
HOST_NAME="$(hostname 2>/dev/null || print -r -- unknown)"
USER_NAME="$(id -un 2>/dev/null || print -r -- unknown)"

# ── Defaults ─────────────────────────────────────────────────────
APP_NAME=""
POLICY_REF=""
POLICY_NAME=""
POLICY_DESCRIPTION=""
POLICY_DIR="${SCRIPT_DIR}/policies"
LIST_POLICIES=0
RESTORE_DIR=""
RESTORE_MODE=0
USE_REGEX=0
DRY_RUN=0
DEEP=0
MAX_DEPTH=5
LOG_FILE=""
JSON_REPORT=""
ASSUME_YES=0
DELETE_MODE="trash"       # trash | permanent
INCLUDE_SYSTEM=0
ALLOW_PROTECTED_DELETE=0
CONTENT_SCAN=1
FORCE_SHORT_NAME=0
QUIET=0
RISK_ACK=""

EXCLUDE_DIRS=()
EXTRA_ROOTS=()
ONLY_ROOTS=()
FOUND_FILES=()
FOUND_DIRS=()
ACTIVE_ROOTS=()
TO_DELETE_FILES=()
TO_DELETE_DIRS=()
TRASH_DIR=""
TRASH_MANIFEST=""
TAB=$'\t'
SEARCH_COUNT=0
FIND_HAS_MAXDEPTH=0
SELECTED_TOTAL=0
DELETE_COUNT=0
FAIL_COUNT=0
RESTORE_COUNT=0
SKIP_COUNT=0

AUDIT_EVENT=()
AUDIT_KIND=()
AUDIT_PATH=()
AUDIT_STATUS=()
AUDIT_DETAIL=()
AUDIT_DEST=()

# zsh associative maps for de-duplication.
typeset -A SEEN_FOUND
typeset -A SEEN_ROOT
typeset -A SEEN_CANDIDATE

# ── Colors ───────────────────────────────────────────────────────
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  RED=$'\033[0;31m'
  GREEN=$'\033[0;32m'
  YELLOW=$'\033[1;33m'
  CYAN=$'\033[0;36m'
  BOLD=$'\033[1m'
  NC=$'\033[0m'
else
  RED=''; GREEN=''; YELLOW=''; CYAN=''; BOLD=''; NC=''
fi

usage() {
  cat <<EOF_USAGE
${BOLD}macOS App Remnant Cleaner ${VERSION}${NC}

${BOLD}Usage:${NC}
  ${SCRIPT_NAME} <app-name> [options]
  ${SCRIPT_NAME} --policy <name-or-file> [options]
  ${SCRIPT_NAME} --restore <trash-quarantine-dir> [--dry-run]

${BOLD}Safe examples:${NC}
  ${SCRIPT_NAME} "MyApp" --dry-run
  ${SCRIPT_NAME} "claude" --dry-run --json-report claude-report.json
  ${SCRIPT_NAME} --policy claude --dry-run --log cleanup.log
  ${SCRIPT_NAME} "com.company.myapp" --regex --dry-run
  ${SCRIPT_NAME} --restore ~/.Trash/app-remnant-cleaner-MyApp-20260701_120000 --dry-run

${BOLD}Options:${NC}
  --dry-run, --preview          Scan or restore preview only; change nothing
  --regex                       Treat <app-name> as an extended regex
  --policy <name-or-file>       Load a safe key=value enterprise policy
  --policy-dir <dir>            Directory for named policies; default: ${POLICY_DIR}
  --list-policies               List available named policies
  --restore <dir>               Restore from a Trash quarantine manifest
  --json-report [file]          Write machine-readable JSON report
  --deep                        Unlimited depth scan
  --max-depth <n>               Default scan depth when supported by find; default: ${MAX_DEPTH}
  --root <dir>                  Add an extra scan root; repeatable
  --only-root <dir>             Scan only this root; repeatable; useful for CI/fixtures
  --exclude <dir>               Exclude directory; repeatable
  --log [file]                  Write a text log; default file if omitted
  --trash                       Move selected items to ~/.Trash quarantine; default
  --permanent                   Permanently delete selected items with rm -rf
  --yes, -y                     Non-interactive: select all matches
  --include-system              Also scan protected system roots like /System and /usr/bin
  --allow-protected-delete      Permit deletion under protected system roots
  --risk-ack I_ACCEPT_RISK      Required for dangerous non-interactive operations
  --no-content-scan             Skip launchd plist content search
  --force-short-name            Allow target names shorter than 3 characters
  --quiet                       Reduce scan output
  --help, -h                    Show help

${BOLD}Policy file format:${NC}
  Safe key=value lines. Supported keys: NAME, DESCRIPTION, TARGET, USE_REGEX,
  MAX_DEPTH, DEEP, INCLUDE_SYSTEM, CONTENT_SCAN, FORCE_SHORT_NAME, DELETE_MODE,
  EXCLUDE, ROOT, ONLY_ROOT.

${BOLD}Notes:${NC}
  • Default deletion mode moves files to a timestamped folder in ~/.Trash.
  • Trash quarantine writes manifest.tsv so --restore can put items back.
  • Protected system paths are never deleted unless --allow-protected-delete is passed.
  • Risky automation such as --yes --permanent requires --risk-ack I_ACCEPT_RISK.
  • Always run --dry-run first for a new target or policy.
EOF_USAGE
}

print_info()  { (( QUIET )) || print -r -- "$*"; }
print_warn()  { print -r -- "${YELLOW}$*${NC}" >&2; }
print_error() { print -r -- "${RED}$*${NC}" >&2; }
die()         { print_error "Error: $*"; exit 1; }

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  print -r -- "$s"
}

strip_quotes() {
  local s="$(trim "$1")"
  if [[ -n "$s" && "${s[1]}" == '"' && "${s[-1]}" == '"' ]]; then
    s="${s[2,-2]}"
  elif [[ -n "$s" && "${s[1]}" == "'" && "${s[-1]}" == "'" ]]; then
    s="${s[2,-2]}"
  fi
  print -r -- "$s"
}

bool_to_int() {
  local v="$(lower "$(strip_quotes "$1")")"
  case "$v" in
    1|true|yes|y|on) print -r -- 1 ;;
    0|false|no|n|off) print -r -- 0 ;;
    *) die "Invalid boolean value in policy: $1" ;;
  esac
}

log_result() {
  local msg="$1"
  if [[ -n "$LOG_FILE" ]]; then
    print -r -- "$msg" >> "$LOG_FILE"
  fi
  return 0
}

require_value() {
  local opt="$1"
  local val="${2:-}"
  [[ -n "$val" && "$val" != --* ]] || die "$opt requires a value"
  print -r -- "$val"
}

lower() {
  print -r -- "${(L)1}"
}

sanitize_name() {
  print -r -- "$1" | tr -cs '[:alnum:]_.-' '_'
}

escape_find_glob() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\*/\\*}"
  s="${s//\?/\\?}"
  s="${s//\[/\\[}"
  s="${s//\]/\\]}"
  print -r -- "$s"
}

json_escape() {
  local s="${1:-}"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  print -r -- "$s"
}

json_bool() {
  (( ${1:-0} )) && print -r -- true || print -r -- false
}

audit_event() {
  AUDIT_EVENT+=("${1:-event}")
  AUDIT_KIND+=("${2:-}")
  AUDIT_PATH+=("${3:-}")
  AUDIT_STATUS+=("${4:-}")
  AUDIT_DETAIL+=("${5:-}")
  AUDIT_DEST+=("${6:-}")
  return 0
}

write_json_string_array() {
  local name="$1"; shift
  local -a values=("$@")
  local i
  print -r -- "  \"${name}\": ["
  for (( i=1; i<=${#values[@]}; i++ )); do
    local comma=","; (( i == ${#values[@]} )) && comma=""
    print -r -- "    \"$(json_escape "${values[$i]}")\"${comma}"
  done
  print -r -- "  ],"
}

write_json_report() {
  [[ -n "$JSON_REPORT" ]] || return 0

  local report="$JSON_REPORT"
  local tmp="${report}.tmp"
  mkdir -p "${report:h}" 2>/dev/null || true

  local ended_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local mode="scan"
  (( RESTORE_MODE )) && mode="restore"

  {
    print -r -- "{"
    print -r -- "  \"schema_version\": \"1.0\","
    print -r -- "  \"tool\": \"macOS App Remnant Cleaner\","
    print -r -- "  \"version\": \"$(json_escape "$VERSION")\","
    print -r -- "  \"run_id\": \"$(json_escape "$RUN_ID")\","
    print -r -- "  \"mode\": \"$(json_escape "$mode")\","
    print -r -- "  \"started_at\": \"$(json_escape "$STARTED_AT")\","
    print -r -- "  \"ended_at\": \"$(json_escape "$ended_at")\","
    print -r -- "  \"hostname\": \"$(json_escape "$HOST_NAME")\","
    print -r -- "  \"user\": \"$(json_escape "$USER_NAME")\","
    print -r -- "  \"target\": \"$(json_escape "$APP_NAME")\","
    print -r -- "  \"policy\": {"
    print -r -- "    \"ref\": \"$(json_escape "$POLICY_REF")\","
    print -r -- "    \"name\": \"$(json_escape "$POLICY_NAME")\","
    print -r -- "    \"description\": \"$(json_escape "$POLICY_DESCRIPTION")\""
    print -r -- "  },"
    print -r -- "  \"flags\": {"
    print -r -- "    \"dry_run\": $(json_bool "$DRY_RUN"),"
    print -r -- "    \"regex\": $(json_bool "$USE_REGEX"),"
    print -r -- "    \"deep\": $(json_bool "$DEEP"),"
    print -r -- "    \"max_depth\": ${MAX_DEPTH},"
    print -r -- "    \"delete_mode\": \"$(json_escape "$DELETE_MODE")\","
    print -r -- "    \"assume_yes\": $(json_bool "$ASSUME_YES"),"
    print -r -- "    \"include_system\": $(json_bool "$INCLUDE_SYSTEM"),"
    print -r -- "    \"allow_protected_delete\": $(json_bool "$ALLOW_PROTECTED_DELETE"),"
    print -r -- "    \"content_scan\": $(json_bool "$CONTENT_SCAN")"
    print -r -- "  },"
    print -r -- "  \"summary\": {"
    print -r -- "    \"locations_scanned\": ${SEARCH_COUNT},"
    print -r -- "    \"files_found\": ${#FOUND_FILES[@]},"
    print -r -- "    \"directories_found\": ${#FOUND_DIRS[@]},"
    print -r -- "    \"total_found\": $(( ${#FOUND_FILES[@]} + ${#FOUND_DIRS[@]} )),"
    print -r -- "    \"selected_total\": ${SELECTED_TOTAL},"
    print -r -- "    \"removed_or_trashed\": ${DELETE_COUNT},"
    print -r -- "    \"restore_count\": ${RESTORE_COUNT},"
    print -r -- "    \"failed\": ${FAIL_COUNT},"
    print -r -- "    \"skipped\": ${SKIP_COUNT}"
    print -r -- "  },"
    write_json_string_array "active_roots" "${ACTIVE_ROOTS[@]}"
    write_json_string_array "excludes" "${EXCLUDE_DIRS[@]}"
    print -r -- "  \"matches\": ["
    local i first=1
    for i in "${FOUND_FILES[@]}"; do
      (( first )) || print -r -- ","
      first=0
      print -n -- "    {\"kind\":\"file\",\"path\":\"$(json_escape "$i")\"}"
    done
    for i in "${FOUND_DIRS[@]}"; do
      (( first )) || print -r -- ","
      first=0
      print -n -- "    {\"kind\":\"directory\",\"path\":\"$(json_escape "$i")\"}"
    done
    print -r -- ""
    print -r -- "  ],"
    print -r -- "  \"audit_events\": ["
    for (( i=1; i<=${#AUDIT_EVENT[@]}; i++ )); do
      local comma=","; (( i == ${#AUDIT_EVENT[@]} )) && comma=""
      print -r -- "    {\"event\":\"$(json_escape "${AUDIT_EVENT[$i]}")\",\"kind\":\"$(json_escape "${AUDIT_KIND[$i]}")\",\"path\":\"$(json_escape "${AUDIT_PATH[$i]}")\",\"status\":\"$(json_escape "${AUDIT_STATUS[$i]}")\",\"detail\":\"$(json_escape "${AUDIT_DETAIL[$i]}")\",\"destination\":\"$(json_escape "${AUDIT_DEST[$i]}")\"}${comma}"
    done
    print -r -- "  ]"
    print -r -- "}"
  } > "$tmp" || die "Could not write JSON report: $report"

  mv -- "$tmp" "$report" || die "Could not finalize JSON report: $report"
  return 0
}

is_under_or_same() {
  local path="$1"
  local parent="$2"
  [[ "$path" == "$parent" || "$path" == "$parent"/* ]]
}

is_protected_path() {
  local p="$1"
  case "$p" in
    /|/bin|/bin/*|/sbin|/sbin/*|/System|/System/*|/usr/bin|/usr/bin/*|/usr/sbin|/usr/sbin/*|/usr/lib|/usr/lib/*|/usr/libexec|/usr/libexec/*|/private/var/vm|/private/var/vm/*|/dev|/dev/*|/proc|/proc/*)
      return 0 ;;
    *)
      return 1 ;;
  esac
}

is_dangerous_exact_path() {
  local p="$1"
  case "$p" in
    /|/Applications|/Library|/System|/Users|/usr|/usr/local|/opt|/var|/private|/private/var|"$HOME"|"$HOME/Library")
      return 0 ;;
    *)
      return 1 ;;
  esac
}

canonical_path() {
  local p="$1"
  if [[ -e "$p" || -L "$p" ]]; then
    print -r -- "${p:A}"
  else
    print -r -- "$p"
  fi
}

resolve_policy_file() {
  local ref="$1"
  local candidate

  if [[ -f "$ref" ]]; then
    print -r -- "${ref:A}"
    return 0
  fi

  for candidate in \
    "${POLICY_DIR}/${ref}" \
    "${POLICY_DIR}/${ref}.policy" \
    "${SCRIPT_DIR}/policies/${ref}" \
    "${SCRIPT_DIR}/policies/${ref}.policy" \
    "./policies/${ref}" \
    "./policies/${ref}.policy"; do
    if [[ -f "$candidate" ]]; then
      print -r -- "${candidate:A}"
      return 0
    fi
  done

  return 1
}

list_policies() {
  local dir="$POLICY_DIR"
  [[ -d "$dir" ]] || die "Policy directory not found: $dir"
  print -r -- "Available policies in $dir:"
  local f
  for f in "$dir"/*.policy(N); do
    local name="${f:t:r}"
    local desc=""
    desc="$(grep -E '^DESCRIPTION=' "$f" 2>/dev/null | head -n 1 | sed 's/^DESCRIPTION=//' | sed 's/^"//' | sed 's/"$//' || true)"
    if [[ -n "$desc" ]]; then
      print -r -- "  - $name: $desc"
    else
      print -r -- "  - $name"
    fi
  done
}

load_policy() {
  local ref="$1"
  [[ -n "$ref" ]] || return 0

  local file
  file="$(resolve_policy_file "$ref")" || die "Policy not found: $ref"
  POLICY_REF="$file"

  local line key value
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="$(trim "$line")"
    [[ -n "$line" ]] || continue
    [[ "$line" == *=* ]] || die "Invalid policy line in $file: $line"

    key="$(trim "${line%%=*}")"
    value="$(strip_quotes "${line#*=}")"
    value="${value//\$HOME/$HOME}"
    [[ "$value" == "~/"* ]] && value="$HOME/${value#~/}"

    case "$key" in
      NAME)                POLICY_NAME="$value" ;;
      DESCRIPTION)         POLICY_DESCRIPTION="$value" ;;
      TARGET)              APP_NAME="$value" ;;
      USE_REGEX)           USE_REGEX="$(bool_to_int "$value")" ;;
      MAX_DEPTH)           MAX_DEPTH="$value" ;;
      DEEP)                DEEP="$(bool_to_int "$value")" ;;
      INCLUDE_SYSTEM)      INCLUDE_SYSTEM="$(bool_to_int "$value")" ;;
      CONTENT_SCAN)        CONTENT_SCAN="$(bool_to_int "$value")" ;;
      FORCE_SHORT_NAME)    FORCE_SHORT_NAME="$(bool_to_int "$value")" ;;
      DELETE_MODE)         DELETE_MODE="$value" ;;
      EXCLUDE)             EXCLUDE_DIRS+=("$value") ;;
      ROOT)                EXTRA_ROOTS+=("$value") ;;
      ONLY_ROOT)           ONLY_ROOTS+=("$value") ;;
      *)                   die "Unsupported policy key in $file: $key" ;;
    esac
  done < "$file"

  [[ "$DELETE_MODE" == "trash" || "$DELETE_MODE" == "permanent" ]] || die "Policy DELETE_MODE must be trash or permanent"
  return 0
}

# ── Pre-parse policy/list/restore so policy defaults can be overridden later ──
preparse_args=("$@")
idx=1
while (( idx <= ${#preparse_args[@]} )); do
  arg="${preparse_args[$idx]}"
  case "$arg" in
    --policy)
      (( idx < ${#preparse_args[@]} )) || die "--policy requires a value"
      POLICY_REF="${preparse_args[$(( idx + 1 ))]}"
      idx=$(( idx + 1 )) ;;
    --policy=*)
      POLICY_REF="${arg#*=}" ;;
    --policy-dir)
      (( idx < ${#preparse_args[@]} )) || die "--policy-dir requires a value"
      POLICY_DIR="${preparse_args[$(( idx + 1 ))]}"
      idx=$(( idx + 1 )) ;;
    --policy-dir=*)
      POLICY_DIR="${arg#*=}" ;;
    --list-policies)
      LIST_POLICIES=1 ;;
    --restore)
      (( idx < ${#preparse_args[@]} )) || die "--restore requires a value"
      RESTORE_MODE=1
      RESTORE_DIR="${preparse_args[$(( idx + 1 ))]}"
      idx=$(( idx + 1 )) ;;
    --restore=*)
      RESTORE_MODE=1
      RESTORE_DIR="${arg#*=}" ;;
    --log|--json-report|--exclude|--max-depth|--root|--scan-root|--only-root|--risk-ack)
      (( idx < ${#preparse_args[@]} )) && idx=$(( idx + 1 )) ;;
  esac
  idx=$(( idx + 1 ))
done

if (( LIST_POLICIES )); then
  list_policies
  exit 0
fi

load_policy "$POLICY_REF"

# ── Argument parsing ─────────────────────────────────────────────
while (( $# > 0 )); do
  case "$1" in
    --regex)                  USE_REGEX=1 ;;
    --dry-run|--preview)      DRY_RUN=1 ;;
    --policy)                 shift ;; # already loaded in pre-parse
    --policy=*)               ;;
    --policy-dir)             shift ;;
    --policy-dir=*)           ;;
    --list-policies)          ;;
    --restore)
      RESTORE_MODE=1
      RESTORE_DIR="$(require_value "$1" "${2:-}")"; shift ;;
    --restore=*)              RESTORE_MODE=1; RESTORE_DIR="${1#*=}" ;;
    --json-report)
      if (( $# > 1 )) && [[ "$2" != --* ]]; then
        JSON_REPORT="$2"; shift
      else
        JSON_REPORT="app-remnant-report-${RUN_ID}.json"
      fi ;;
    --json-report=*)          JSON_REPORT="${1#*=}" ;;
    --deep)                   DEEP=1 ;;
    --max-depth)
      MAX_DEPTH="$(require_value "$1" "${2:-}")"; shift ;;
    --max-depth=*)            MAX_DEPTH="${1#*=}" ;;
    --root|--scan-root)
      EXTRA_ROOTS+=("$(require_value "$1" "${2:-}")"); shift ;;
    --root=*|--scan-root=*)   EXTRA_ROOTS+=("${1#*=}") ;;
    --only-root)
      ONLY_ROOTS+=("$(require_value "$1" "${2:-}")"); shift ;;
    --only-root=*)            ONLY_ROOTS+=("${1#*=}") ;;
    --exclude)
      EXCLUDE_DIRS+=("$(require_value "$1" "${2:-}")"); shift ;;
    --exclude=*)              EXCLUDE_DIRS+=("${1#*=}") ;;
    --log)
      if (( $# > 1 )) && [[ "$2" != --* ]]; then
        LOG_FILE="$2"; shift
      else
        LOG_FILE="cleanup-${RUN_ID}.log"
      fi ;;
    --log=*)                  LOG_FILE="${1#*=}" ;;
    --trash)                  DELETE_MODE="trash" ;;
    --permanent)              DELETE_MODE="permanent" ;;
    --yes|-y)                 ASSUME_YES=1 ;;
    --include-system)         INCLUDE_SYSTEM=1 ;;
    --allow-protected-delete) ALLOW_PROTECTED_DELETE=1 ;;
    --risk-ack)
      RISK_ACK="$(require_value "$1" "${2:-}")"; shift ;;
    --risk-ack=*)             RISK_ACK="${1#*=}" ;;
    --no-content-scan)        CONTENT_SCAN=0 ;;
    --force-short-name)       FORCE_SHORT_NAME=1 ;;
    --quiet)                  QUIET=1 ;;
    --help|-h)                usage; exit 0 ;;
    --)                       shift; break ;;
    -*)                       die "Unknown option: $1" ;;
    *)
      if [[ -z "$APP_NAME" || -n "$POLICY_REF" ]]; then
        # Positional target overrides policy target.
        APP_NAME="$1"
      else
        die "Only one app name/pattern is supported. Quote names with spaces."
      fi ;;
  esac
  shift
done

case "$MAX_DEPTH" in
  ""|*[!0-9]*) die "--max-depth must be a positive integer" ;;
esac
(( MAX_DEPTH > 0 )) || die "--max-depth must be greater than zero"
[[ "$DELETE_MODE" == "trash" || "$DELETE_MODE" == "permanent" ]] || die "Delete mode must be trash or permanent"

if (( ASSUME_YES )) && { [[ "$DELETE_MODE" == "permanent" ]] || (( ALLOW_PROTECTED_DELETE )); }; then
  [[ "$RISK_ACK" == "I_ACCEPT_RISK" ]] || die "Dangerous non-interactive operation requires --risk-ack I_ACCEPT_RISK"
fi

APP_LOWER="$(lower "$APP_NAME")"
APP_SAFE="$(sanitize_name "${APP_NAME:-restore}")"

restore_quarantine() {
  local dir="$(canonical_path "$RESTORE_DIR")"
  local manifest="$dir/manifest.tsv"
  [[ -d "$dir" ]] || die "Restore directory not found: $dir"
  [[ -f "$manifest" ]] || die "No manifest.tsv found in quarantine. This folder cannot be safely restored automatically."

  print_info ""
  print_info "${BOLD}${CYAN}macOS App Remnant Cleaner restore mode v${VERSION}${NC}"
  print_info "  Quarantine: $dir"
  print_info "  Dry run:    $([[ $DRY_RUN -eq 1 ]] && print Yes || print No)"
  print_info ""

  local line dest original kind parent
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    [[ "$line" == \#* ]] && continue

    dest="${line%%${TAB}*}"
    local rest="${line#*${TAB}}"
    original="${rest%%${TAB}*}"
    kind="${rest#*${TAB}}"

    if [[ ! -e "$dest" && ! -L "$dest" ]]; then
      print_warn "Missing quarantined item, skipping: $dest"
      SKIP_COUNT=$(( SKIP_COUNT + 1 ))
      audit_event "restore" "$kind" "$original" "missing_quarantine_item" "source=$dest" ""
      continue
    fi

    if [[ -e "$original" || -L "$original" ]]; then
      print_warn "Original path already exists, skipping: $original"
      SKIP_COUNT=$(( SKIP_COUNT + 1 ))
      audit_event "restore" "$kind" "$original" "skipped_existing_path" "source=$dest" ""
      continue
    fi

    if (( DRY_RUN )); then
      print -r -- "  ${CYAN}→${NC} Would restore $kind: $original"
      audit_event "restore" "$kind" "$original" "dry_run" "source=$dest" ""
      continue
    fi

    parent="${original:h}"
    mkdir -p "$parent" || { print_warn "Could not create parent: $parent"; FAIL_COUNT=$(( FAIL_COUNT + 1 )); continue; }
    if mv -- "$dest" "$original" 2>/dev/null; then
      print -r -- "  ${GREEN}✓${NC} Restored $kind: $original"
      RESTORE_COUNT=$(( RESTORE_COUNT + 1 ))
      audit_event "restore" "$kind" "$original" "restored" "source=$dest" ""
    else
      print -r -- "  ${RED}✗${NC} Failed restore: $original"
      FAIL_COUNT=$(( FAIL_COUNT + 1 ))
      audit_event "restore" "$kind" "$original" "failed" "source=$dest" ""
    fi
  done < "$manifest"

  print -r -- ""
  print -r -- "${BOLD}Restore summary:${NC} restored=${RESTORE_COUNT}, skipped=${SKIP_COUNT}, failed=${FAIL_COUNT}"
  write_json_report
  [[ -n "$JSON_REPORT" ]] && print -r -- "JSON report saved to: $JSON_REPORT"
  return 0
}

if (( RESTORE_MODE )); then
  restore_quarantine
  exit 0
fi

[[ -n "$APP_NAME" ]] || { usage; exit 1; }

if (( ! FORCE_SHORT_NAME )); then
  if (( USE_REGEX )); then
    (( ${#APP_NAME} >= 3 )) || die "Regex target is too short. Use --force-short-name only if you are certain."
  else
    (( ${#APP_LOWER} >= 3 )) || die "Target is too short. Use --force-short-name only if you are certain."
  fi
fi

if (( USE_REGEX )); then
  set +e
  grep -E -- "$APP_NAME" /dev/null >/dev/null 2>&1
  rc=$?
  set -e
  (( rc == 2 )) && die "Invalid regex: $APP_NAME"
fi

if find . -maxdepth 0 -print >/dev/null 2>&1; then
  FIND_HAS_MAXDEPTH=1
fi

# ── Root configuration ───────────────────────────────────────────
BASE_ROOTS=(
  "/Applications"
  "$HOME/Applications"

  "/Library/Application Support"
  "/Library/Preferences"
  "/Library/Caches"
  "/Library/Logs"
  "/Library/LaunchAgents"
  "/Library/LaunchDaemons"
  "/Library/PrivilegedHelperTools"
  "/Library/Extensions"
  "/Library/Frameworks"
  "/Library/Receipts"
  "/Library/PreferencePanes"
  "/Library/Internet Plug-Ins"
  "/Library/Input Methods"
  "/Library/QuickLook"
  "/Library/Spotlight"
  "/Library/Services"

  "$HOME/Library/Application Support"
  "$HOME/Library/Preferences"
  "$HOME/Library/Caches"
  "$HOME/Library/Logs"
  "$HOME/Library/Saved Application State"
  "$HOME/Library/Containers"
  "$HOME/Library/Group Containers"
  "$HOME/Library/WebKit"
  "$HOME/Library/LaunchAgents"
  "$HOME/Library/PreferencePanes"
  "$HOME/Library/Internet Plug-Ins"
  "$HOME/Library/Input Methods"
  "$HOME/Library/Frameworks"
  "$HOME/Library/QuickLook"
  "$HOME/Library/Spotlight"
  "$HOME/Library/Services"

  "/usr/local"
  "/opt/homebrew"
  "/opt/local"
  "/opt"
  "/nix"
  "/sw"
  "/usr/pkg"

  "$HOME/.config"
  "$HOME/.local"
  "$HOME/.npm"
  "$HOME/.yarn"
  "$HOME/.pnpm-store"
  "$HOME/.gem"
  "$HOME/.rbenv"
  "$HOME/.rvm"
  "$HOME/.nvm"
  "$HOME/.pyenv"
  "$HOME/.conda"
  "$HOME/.pip"
  "$HOME/.cargo"
  "$HOME/.rustup"
  "$HOME/.go"
  "$HOME/go"
  "$HOME/.nix-profile"
  "$HOME/.guix-profile"
)

SYSTEM_ROOTS=(
  "/System/Applications"
  "/System/Library/Extensions"
  "/System/Library/LaunchAgents"
  "/System/Library/LaunchDaemons"
  "/System/Library/Frameworks"
  "/System/Library/PreferencePanes"
  "/usr/bin"
  "/usr/sbin"
  "/usr/lib"
  "/usr/libexec"
  "/usr/share"
  "/private/etc"
  "/private/var/db"
  "/private/var/cache"
  "/private/var/log"
)

DEFAULT_PRUNES=(
  "/dev"
  "/proc"
  "/private/var/vm"
  "/System/Volumes/Data/private/var/vm"
  "/.Spotlight-V100"
  "/.fseventsd"
  "/.DocumentRevisions-V100"
  "$HOME/Library/Messages"
  "$HOME/Library/Mail/V*/MailData"
  "$HOME/Library/Photos"
  "$HOME/Pictures/Photos Library.photoslibrary"
)

add_root() {
  local raw="$1"
  [[ -d "$raw" ]] || return 0

  local root="$(canonical_path "$raw")"
  (( ${+SEEN_ROOT[$root]} )) && return 0

  local existing
  for existing in "${ACTIVE_ROOTS[@]}"; do
    if is_under_or_same "$root" "$existing"; then
      return 0
    fi
  done

  SEEN_ROOT[$root]=1
  ACTIVE_ROOTS+=("$root")
}

if (( ${#ONLY_ROOTS[@]} > 0 )); then
  for root in "${ONLY_ROOTS[@]}"; do add_root "$root"; done
else
  for root in "${BASE_ROOTS[@]}"; do add_root "$root"; done
  if (( INCLUDE_SYSTEM )); then
    for root in "${SYSTEM_ROOTS[@]}"; do add_root "$root"; done
  fi
  for root in "${EXTRA_ROOTS[@]}"; do add_root "$root"; done
fi

# ── Matching setup ───────────────────────────────────────────────
MATCH_CANDIDATES=()
if (( ! USE_REGEX )); then
  raw_candidates=(
    "$APP_NAME"
    "$APP_LOWER"
    "${APP_LOWER}.app"
    ".${APP_LOWER}"
    "com.${APP_LOWER}"
    "org.${APP_LOWER}"
    "net.${APP_LOWER}"
    "io.${APP_LOWER}"
    "$(print -r -- "$APP_LOWER" | tr ' ' '-')"
    "$(print -r -- "$APP_LOWER" | tr ' ' '.')"
    "$(print -r -- "$APP_LOWER" | tr ' ' '_')"
  )

  for candidate in "${raw_candidates[@]}"; do
    [[ -n "$candidate" ]] || continue
    (( ${+SEEN_CANDIDATE[$candidate]} )) && continue
    SEEN_CANDIDATE[$candidate]=1
    MATCH_CANDIDATES+=("$candidate")
  done
fi

matches_name() {
  local path="$1"
  local base="${path:t}"

  if (( USE_REGEX )); then
    local base_lower="$(lower "$base")"
    local regex_lower="$(lower "$APP_NAME")"
    [[ "$base_lower" =~ $regex_lower ]]
    return $?
  fi

  local base_lower="$(lower "$base")"
  local c
  for c in "${MATCH_CANDIDATES[@]}"; do
    [[ "$base_lower" == *"$(lower "$c")"* ]] && return 0
  done
  return 1
}

build_find_name_expr() {
  FIND_NAME_EXPR=()
  local c escaped
  for c in "${MATCH_CANDIDATES[@]}"; do
    escaped="$(escape_find_glob "$c")"
    [[ -n "$escaped" ]] || continue
    (( ${#FIND_NAME_EXPR[@]} > 0 )) && FIND_NAME_EXPR+=( -o )
    FIND_NAME_EXPR+=( -iname "*${escaped}*" )
  done
  FIND_NAME_EXPR=( '(' "${FIND_NAME_EXPR[@]}" ')' )
}

build_prune_expr() {
  PRUNE_EXPR=()
  local p
  for p in "${DEFAULT_PRUNES[@]}" "${EXCLUDE_DIRS[@]}"; do
    [[ -n "$p" ]] || continue
    (( ${#PRUNE_EXPR[@]} > 0 )) && PRUNE_EXPR+=( -o )
    PRUNE_EXPR+=( -path "$p" -o -path "$p/*" )
  done
}

within_depth() {
  local root="$1"
  local path="$2"
  (( DEEP )) && return 0
  (( FIND_HAS_MAXDEPTH )) && return 0

  local rel="${path#$root}"
  rel="${rel#/}"
  [[ -z "$rel" ]] && return 0

  local -a parts
  parts=("${(@s:/:)rel}")
  (( ${#parts[@]} <= MAX_DEPTH ))
}

add_found() {
  local path="$1"
  [[ -e "$path" || -L "$path" ]] || return 0

  local canon="$(canonical_path "$path")"
  (( ${+SEEN_FOUND[$canon]} )) && return 0
  SEEN_FOUND[$canon]=1

  local kind="file"
  if [[ -d "$canon" && ! -L "$canon" ]]; then
    kind="directory"
    FOUND_DIRS+=("$canon")
  else
    FOUND_FILES+=("$canon")
  fi

  print_info "  ${CYAN}→${NC} $canon"
  log_result "FOUND: $canon"
  audit_event "found" "$kind" "$canon" "matched" "" ""
  return 0
}

scan_root() {
  local root="$1"
  local item
  local -a depth_args
  depth_args=()

  if (( ! DEEP && FIND_HAS_MAXDEPTH )); then
    depth_args=( -maxdepth "$MAX_DEPTH" )
  fi

  if (( USE_REGEX )); then
    while IFS= read -r -d '' item; do
      within_depth "$root" "$item" || continue
      matches_name "$item" && add_found "$item"
    done < <(find "$root" "${depth_args[@]}" '(' "${PRUNE_EXPR[@]}" ')' -prune -o -print0 2>/dev/null || true)
  else
    while IFS= read -r -d '' item; do
      within_depth "$root" "$item" || continue
      add_found "$item"
    done < <(find "$root" "${depth_args[@]}" '(' "${PRUNE_EXPR[@]}" ')' -prune -o "${FIND_NAME_EXPR[@]}" -print0 2>/dev/null || true)
  fi
}

scan_hidden_home_items() {
  local item
  for item in "$HOME"/.*(N); do
    [[ "${item:t}" == "." || "${item:t}" == ".." ]] && continue
    matches_name "$item" && add_found "$item"
  done
}

scan_launchd_content() {
  (( CONTENT_SCAN )) || return 0

  local dirs=(
    "$HOME/Library/LaunchAgents"
    "/Library/LaunchAgents"
    "/Library/LaunchDaemons"
  )
  (( INCLUDE_SYSTEM )) && dirs+=( "/System/Library/LaunchAgents" "/System/Library/LaunchDaemons" )

  local ldir plist
  for ldir in "${dirs[@]}"; do
    [[ -d "$ldir" ]] || continue
    for plist in "$ldir"/*.plist(N); do
      if (( USE_REGEX )); then
        if grep -Eiq -- "$APP_NAME" "$plist" 2>/dev/null; then
          add_found "$plist"
        fi
      else
        if grep -Fiq -- "$APP_NAME" "$plist" 2>/dev/null; then
          add_found "$plist"
        fi
      fi
    done
  done
}

# ── Logging/header ───────────────────────────────────────────────
if [[ -n "$LOG_FILE" ]]; then
  : > "$LOG_FILE" || die "Cannot write log file: $LOG_FILE"
  log_result "# macOS App Remnant Cleaner log - $(date)"
  log_result "# Version: $VERSION"
  log_result "# Run ID: $RUN_ID"
  log_result "# Host: $HOST_NAME"
  log_result "# User: $USER_NAME"
  log_result "# Target: $APP_NAME"
  log_result "# Policy: ${POLICY_REF:-none}"
  log_result "# Regex: $USE_REGEX"
  log_result "# Mode: $DELETE_MODE"
  log_result ""
fi

print_info ""
print_info "${BOLD}${CYAN}╔══════════════════════════════════════════════╗${NC}"
print_info "${BOLD}${CYAN}║       macOS App Remnant Cleaner v${VERSION}       ║${NC}"
print_info "${BOLD}${CYAN}╚══════════════════════════════════════════════╝${NC}"
print_info ""
print_info "  ${BOLD}Run ID:${NC}          $RUN_ID"
print_info "  ${BOLD}Target:${NC}          $APP_NAME"
print_info "  ${BOLD}Policy:${NC}          ${POLICY_NAME:-${POLICY_REF:-none}}"
print_info "  ${BOLD}Regex:${NC}           $([[ $USE_REGEX -eq 1 ]] && print Yes || print No)"
print_info "  ${BOLD}Dry run:${NC}         $([[ $DRY_RUN -eq 1 ]] && print Yes || print No)"
print_info "  ${BOLD}Delete mode:${NC}     $DELETE_MODE"
print_info "  ${BOLD}Deep scan:${NC}       $([[ $DEEP -eq 1 ]] && print 'Yes' || print "No, max depth ${MAX_DEPTH}")"
print_info "  ${BOLD}System roots:${NC}    $([[ $INCLUDE_SYSTEM -eq 1 ]] && print Included || print 'Skipped; pass --include-system to scan')"
print_info "  ${BOLD}Active roots:${NC}    ${#ACTIVE_ROOTS[@]}"
print_info "  ${BOLD}Log file:${NC}        ${LOG_FILE:-none}"
print_info "  ${BOLD}JSON report:${NC}     ${JSON_REPORT:-none}"
print_info ""

if (( ! FIND_HAS_MAXDEPTH && ! DEEP )); then
  print_warn "Note: this find does not support -maxdepth. Results are depth-filtered after scanning, which may be slower."
fi

build_prune_expr
(( ! USE_REGEX )) && build_find_name_expr

print_info "${BOLD}${YELLOW}🔍 Scanning app-remnant locations...${NC}"
print_info ""

for root in "${ACTIVE_ROOTS[@]}"; do
  [[ -d "$root" ]] || continue
  SEARCH_COUNT=$(( SEARCH_COUNT + 1 ))
  scan_root "$root"
done

print_info ""
print_info "${BOLD}${YELLOW}🔍 Scanning top-level hidden home items...${NC}"
print_info ""
scan_hidden_home_items

print_info ""
print_info "${BOLD}${YELLOW}🔍 Scanning launchd plist content...${NC}"
print_info ""
scan_launchd_content

TOTAL=$(( ${#FOUND_FILES[@]} + ${#FOUND_DIRS[@]} ))

print -r -- ""
print -r -- "${BOLD}════════════════════════════════════════════════${NC}"
print -r -- ""
print -r -- "  ${BOLD}Locations scanned:${NC}   $SEARCH_COUNT"
print -r -- "  ${BOLD}Files found:${NC}        ${#FOUND_FILES[@]}"
print -r -- "  ${BOLD}Directories found:${NC}   ${#FOUND_DIRS[@]}"
print -r -- "  ${BOLD}Total unique items:${NC}  $TOTAL"
print -r -- ""

if (( TOTAL == 0 )); then
  print -r -- "  ${GREEN}✅ No remnants found for: $APP_NAME${NC}"
  write_json_report
  [[ -n "$JSON_REPORT" ]] && print -r -- "  JSON report saved to: $JSON_REPORT"
  exit 0
fi

if (( DRY_RUN )); then
  print -r -- "  ${YELLOW}⚠️  Dry run — no files deleted${NC}"
  write_json_report
  [[ -n "$LOG_FILE" ]] && print -r -- "  Log saved to: $LOG_FILE"
  [[ -n "$JSON_REPORT" ]] && print -r -- "  JSON report saved to: $JSON_REPORT"
  exit 0
fi

confirm() {
  local prompt="$1"
  local ans=""
  print -n -- "$prompt [y/N]: "
  read -r ans
  [[ "$ans" == [Yy] ]]
}

confirm_phrase() {
  local expected="$1"
  local ans=""
  print -r -- "Type ${BOLD}${expected}${NC} to confirm:"
  read -r ans
  [[ "$ans" == "$expected" ]]
}

select_items() {
  if (( ASSUME_YES )); then
    TO_DELETE_FILES=("${FOUND_FILES[@]}")
    TO_DELETE_DIRS=("${FOUND_DIRS[@]}")
    return 0
  fi

  print -r -- "  ${RED}${BOLD}⚠️  Review before deleting.${NC}"
  print -r -- ""
  print -r -- "  ${BOLD}Options:${NC}"
  print -r -- "    ${CYAN}[y]${NC}   Select all found items"
  print -r -- "    ${CYAN}[i]${NC}   Review each item individually"
  print -r -- "    ${CYAN}[d]${NC}   Select directories only"
  print -r -- "    ${CYAN}[f]${NC}   Select files only"
  print -r -- "    ${CYAN}[N]${NC}   Cancel"
  print -r -- ""

  local choice=""
  print -n -- "Choice [N/y/i/d/f]: "
  read -r choice

  case "$choice" in
    y|Y)
      TO_DELETE_FILES=("${FOUND_FILES[@]}")
      TO_DELETE_DIRS=("${FOUND_DIRS[@]}") ;;
    i|I)
      local f d
      for f in "${FOUND_FILES[@]}"; do
        confirm "Delete file: $f" && TO_DELETE_FILES+=("$f")
      done
      for d in "${FOUND_DIRS[@]}"; do
        confirm "Delete directory: $d" && TO_DELETE_DIRS+=("$d")
      done ;;
    d|D)
      TO_DELETE_DIRS=("${FOUND_DIRS[@]}") ;;
    f|F)
      TO_DELETE_FILES=("${FOUND_FILES[@]}") ;;
    *)
      print -r -- "  ${YELLOW}Cancelled.${NC}"
      write_json_report
      exit 0 ;;
  esac
}

prune_nested_selection() {
  local -a kept_dirs kept_files sorted_dirs
  local d f parent nested

  sorted_dirs=("${(@on)TO_DELETE_DIRS}")
  kept_dirs=()

  for d in "${sorted_dirs[@]}"; do
    nested=0
    for parent in "${kept_dirs[@]}"; do
      if is_under_or_same "$d" "$parent"; then
        nested=1
        break
      fi
    done
    (( nested )) || kept_dirs+=("$d")
  done

  kept_files=()
  for f in "${TO_DELETE_FILES[@]}"; do
    nested=0
    for parent in "${kept_dirs[@]}"; do
      if is_under_or_same "$f" "$parent"; then
        nested=1
        audit_event "selection" "file" "$f" "pruned_nested" "covered_by=$parent" ""
        break
      fi
    done
    (( nested )) || kept_files+=("$f")
  done

  TO_DELETE_DIRS=("${kept_dirs[@]}")
  TO_DELETE_FILES=("${kept_files[@]}")
}

filter_protected_selection() {
  local -a safe_files safe_dirs
  local item
  safe_files=(); safe_dirs=()

  for item in "${TO_DELETE_FILES[@]}"; do
    if is_dangerous_exact_path "$item"; then
      print_warn "Skipping dangerous exact path: $item"
      log_result "SKIPPED DANGEROUS: $item"
      audit_event "skip" "file" "$item" "dangerous_exact_path" "" ""
      SKIP_COUNT=$(( SKIP_COUNT + 1 ))
    elif is_protected_path "$item" && (( ! ALLOW_PROTECTED_DELETE )); then
      print_warn "Skipping protected path: $item"
      log_result "SKIPPED PROTECTED: $item"
      audit_event "skip" "file" "$item" "protected_path" "" ""
      SKIP_COUNT=$(( SKIP_COUNT + 1 ))
    else
      safe_files+=("$item")
    fi
  done

  for item in "${TO_DELETE_DIRS[@]}"; do
    if is_dangerous_exact_path "$item"; then
      print_warn "Skipping dangerous exact path: $item"
      log_result "SKIPPED DANGEROUS: $item"
      audit_event "skip" "directory" "$item" "dangerous_exact_path" "" ""
      SKIP_COUNT=$(( SKIP_COUNT + 1 ))
    elif is_protected_path "$item" && (( ! ALLOW_PROTECTED_DELETE )); then
      print_warn "Skipping protected path: $item"
      log_result "SKIPPED PROTECTED: $item"
      audit_event "skip" "directory" "$item" "protected_path" "" ""
      SKIP_COUNT=$(( SKIP_COUNT + 1 ))
    else
      safe_dirs+=("$item")
    fi
  done

  TO_DELETE_FILES=("${safe_files[@]}")
  TO_DELETE_DIRS=("${safe_dirs[@]}")
}

unload_launchd_plist() {
  local plist="$1"
  [[ "$plist" == *.plist ]] || return 0
  [[ -f "$plist" || -L "$plist" ]] || return 0

  local uid domain label
  uid="$(id -u)"
  label="${plist:t:r}"

  case "$plist" in
    "$HOME/Library/LaunchAgents"/*) domain="gui/$uid" ;;
    /Library/LaunchAgents/*)        domain="gui/$uid" ;;
    /Library/LaunchDaemons/*)       domain="system" ;;
    /System/Library/LaunchAgents/*) domain="gui/$uid" ;;
    /System/Library/LaunchDaemons/*) domain="system" ;;
    *)                              domain="" ;;
  esac

  if [[ -n "$domain" ]]; then
    launchctl bootout "$domain" "$plist" >/dev/null 2>&1 || launchctl unload "$plist" >/dev/null 2>&1 || true
  else
    launchctl unload "$plist" >/dev/null 2>&1 || true
  fi

  log_result "UNLOAD ATTEMPT: $label ($plist)"
  audit_event "launchd_unload" "plist" "$plist" "attempted" "label=$label domain=$domain" ""
}

prepare_trash_dir() {
  [[ "$DELETE_MODE" == "trash" ]] || return 0
  TRASH_DIR="$HOME/.Trash/app-remnant-cleaner-${APP_SAFE}-$(date +%Y%m%d_%H%M%S)"
  mkdir -p "$TRASH_DIR" || die "Could not create Trash quarantine: $TRASH_DIR"
  TRASH_MANIFEST="$TRASH_DIR/manifest.tsv"
  print -r -- "# destination<TAB>original<TAB>kind" > "$TRASH_MANIFEST"
  log_result "TRASH QUARANTINE: $TRASH_DIR"
}

trash_destination_for() {
  local path="$1"
  local base="${path:t}"
  local hash
  hash="$(print -r -- "$path" | cksum | awk '{print $1}')"
  print -r -- "$TRASH_DIR/${hash}-${base}"
}

record_trash_manifest() {
  local dest="$1"
  local original="$2"
  local kind="$3"
  [[ -n "$TRASH_MANIFEST" ]] || return 0
  print -r -- "${dest}	${original}	${kind}" >> "$TRASH_MANIFEST"
}

delete_one() {
  local item="$1"
  local kind="$2"

  if [[ "$DELETE_MODE" == "trash" ]]; then
    local dest="$(trash_destination_for "$item")"
    if mv -- "$item" "$dest" 2>/dev/null; then
      print -r -- "  ${GREEN}✓${NC} Moved $kind to Trash quarantine: $item"
      log_result "TRASHED $kind: $item -> $dest"
      record_trash_manifest "$dest" "$item" "$kind"
      audit_event "remove" "$kind" "$item" "trashed" "" "$dest"
      return 0
    fi
  else
    if rm -rf -- "$item" 2>/dev/null; then
      print -r -- "  ${GREEN}✓${NC} Deleted $kind: $item"
      log_result "DELETED $kind: $item"
      audit_event "remove" "$kind" "$item" "deleted" "" ""
      return 0
    fi
  fi

  print -r -- "  ${RED}✗${NC} Failed $kind: $item"
  log_result "FAILED $kind: $item"
  audit_event "remove" "$kind" "$item" "failed" "" ""
  return 1
}

select_items
prune_nested_selection
filter_protected_selection

SELECTED_TOTAL=$(( ${#TO_DELETE_FILES[@]} + ${#TO_DELETE_DIRS[@]} ))
if (( SELECTED_TOTAL == 0 )); then
  print -r -- "  ${YELLOW}No selected items are eligible for deletion.${NC}"
  write_json_report
  [[ -n "$JSON_REPORT" ]] && print -r -- "  JSON report saved to: $JSON_REPORT"
  exit 0
fi

print -r -- ""
print -r -- "  ${BOLD}Selected:${NC} ${#TO_DELETE_FILES[@]} files, ${#TO_DELETE_DIRS[@]} directories"
print -r -- "  ${BOLD}Mode:${NC}     $DELETE_MODE"
print -r -- ""

if (( ! ASSUME_YES )); then
  if [[ "$DELETE_MODE" == "permanent" ]]; then
    confirm_phrase "PERMANENT DELETE" || { print_warn "Cancelled."; write_json_report; exit 0; }
  else
    confirm_phrase "MOVE TO TRASH" || { print_warn "Cancelled."; write_json_report; exit 0; }
  fi
fi

prepare_trash_dir

print -r -- ""
print -r -- "${BOLD}${YELLOW}🔄 Unloading selected launchd plists before removal...${NC}"
print -r -- ""
for plist in "${TO_DELETE_FILES[@]}"; do
  unload_launchd_plist "$plist"
done

print -r -- ""
print -r -- "${BOLD}${RED}🗑️  Removing selected items...${NC}"
print -r -- ""

for d in "${TO_DELETE_DIRS[@]}"; do
  if [[ -d "$d" && ! -L "$d" ]]; then
    if delete_one "$d" "directory"; then
      DELETE_COUNT=$(( DELETE_COUNT + 1 ))
    else
      FAIL_COUNT=$(( FAIL_COUNT + 1 ))
    fi
  fi
done

for f in "${TO_DELETE_FILES[@]}"; do
  if [[ -e "$f" || -L "$f" ]]; then
    if delete_one "$f" "file"; then
      DELETE_COUNT=$(( DELETE_COUNT + 1 ))
    else
      FAIL_COUNT=$(( FAIL_COUNT + 1 ))
    fi
  fi
done

write_json_report

print -r -- ""
print -r -- "${BOLD}════════════════════════════════════════════════${NC}"
print -r -- ""
print -r -- "  ${GREEN}${BOLD}✅ Cleanup complete${NC}"
print -r -- ""
print -r -- "  ${BOLD}Removed:${NC} $DELETE_COUNT"
print -r -- "  ${BOLD}Failed:${NC}  $FAIL_COUNT"

if [[ "$DELETE_MODE" == "trash" && -n "$TRASH_DIR" ]]; then
  print -r -- "  ${BOLD}Trash quarantine:${NC} $TRASH_DIR"
  print -r -- "  ${BOLD}Restore:${NC} ${SCRIPT_NAME} --restore '$TRASH_DIR'"
fi

if (( FAIL_COUNT > 0 )); then
  print -r -- ""
  print_warn "Some items may require Full Disk Access, admin permission, or manual review."
fi

[[ -n "$LOG_FILE" ]] && print -r -- "  ${BOLD}Log saved to:${NC} $LOG_FILE"
[[ -n "$JSON_REPORT" ]] && print -r -- "  ${BOLD}JSON report saved to:${NC} $JSON_REPORT"

print -r -- ""
print -r -- "${BOLD}Post-cleanup suggestions:${NC}"
print -r -- "   • Restart your Mac to release locked files"
print -r -- "   • Check Activity Monitor for lingering processes"
print -r -- "   • Review System Settings → General → Login Items"
print -r -- "   • Empty Trash only after you confirm the app still works as expected"
print -r -- ""
