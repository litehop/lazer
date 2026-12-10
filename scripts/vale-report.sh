#!/usr/bin/env bash
# Advisory Vale prose lint over human-facing docs (README, CONTRIBUTING, SECURITY,
# docs/). Config: .vale.ini; rule map: .vale/README.md.
#
# Usage: scripts/vale-report.sh [--github] [PATH...]
#   --github  also print GitHub Actions ::warning annotations
# Exits 0 unless Vale itself fails to run.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"

GITHUB=0
PATHS=()
for arg in "$@"; do
  case "$arg" in
    --github) GITHUB=1 ;;
    *) PATHS+=("$arg") ;;
  esac
done
if [ "${#PATHS[@]}" -eq 0 ]; then
  PATHS=(README.md CONTRIBUTING.md SECURITY.md docs)
fi

if ! command -v vale >/dev/null 2>&1; then
  echo "vale-report: vale not installed (https://vale.sh)" >&2
  exit 2
fi

# bounded SECONDS cmd...: kills cmd and its children after SECONDS; 124 on timeout.
# (No coreutils timeout on macOS.)
kill_tree() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done
  kill "$1" 2>/dev/null || true
}

bounded() {
  local secs="$1" p w rc=0
  shift
  "$@" &
  p=$!
  { sleep "$secs"; kill_tree "$p"; } >/dev/null 2>&1 &
  w=$!
  wait "$p" || rc=$?
  kill_tree "$w"
  wait "$w" 2>/dev/null || true
  [ "$rc" -lt 128 ] || rc=124
  return "$rc"
}

if [ ! -d .vale/styles/Google ]; then
  # Style packages download from GitHub; transient E100 failures are common and
  # a hung download must not stall the job, so each attempt is time-bounded.
  attempt=1
  until bounded "${VALE_SYNC_TIMEOUT:-120}" vale sync >&2; do
    if [ "$attempt" -ge 4 ]; then
      echo "vale-report: vale sync failed after $attempt attempts" >&2
      exit 2
    fi
    sleep $(( attempt * ${VALE_SYNC_BACKOFF:-5} ))
    attempt=$(( attempt + 1 ))
  done
fi

ERR="$(mktemp)"
trap 'rm -f "$ERR"' EXIT

# --no-exit: alerts alone never fail the run; a non-zero status here means
# Vale could not run (bad config, missing styles, unreadable path).
if ! JSON="$(vale --no-exit --output=JSON "${PATHS[@]}" 2>"$ERR")"; then
  cat "$ERR" >&2
  echo "vale-report: vale failed to run" >&2
  exit 2
fi
cat "$ERR" >&2

echo "== Vale advisory report =="
echo "$JSON" | jq -r '
  to_entries | map(select(.value | length > 0)) |
  (map(.value | length) | add // 0) as $total |
  "alerts: \($total) in \(length) file(s)",
  "",
  "-- per file --",
  (sort_by(-(.value | length))[] | "\(.value | length)\t\(.key)"),
  "",
  "-- per rule --",
  ([.[] | .value[]] | group_by(.Check) | map({c: .[0].Check, n: length}) | sort_by(-.n)[] | "\(.n)\t\(.c)")'

echo
echo "-- lazer rules (house-rule enforcement) --"
echo "$JSON" | jq -r '
  [to_entries[] | .key as $f | .value[] | select(.Check | startswith("lazer")) |
   "\($f):\(.Line):\(.Span[0]): [\(.Severity)] \(.Check): \(.Message)"] |
  if length == 0 then "none" else .[] end'

if [ "$GITHUB" = 1 ]; then
  echo "$JSON" | jq -r '
    to_entries[] | .key as $f | .value[] |
    "::warning file=\($f),line=\(.Line),title=\(.Check)::\(.Message | gsub("\n"; " "))"'
fi
exit 0
