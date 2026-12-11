#!/usr/bin/env bash
# Checks tracked files for bead-ID references (lazer-XXX, optionally dotted
# like lazer-498.2). Two zones, one rule each:
#
#   Code zone (everything except .beads/, ai/, docs/, .github/): an ID of an
#     existing bead fails. Bead IDs rot: once the bead closes, a comment
#     citing it is an unexplained token. Context belongs in git/PR history.
#
#   Docs zone (ai/, docs/, .github/): citing a bead is allowed, but the ID
#     must exist. An unknown ID is a typo or a fabricated reference.
#
# Existence comes from one `bd list` call. Without `bd` (CI) the lookup is
# skipped and the check passes with a notice; with `bd` present but failing
# or empty it fails, so a broken lookup never reads as a clean run.
#
# The regex is word-anchored: lazer-abc must not be a slice of a longer
# hyphenated or alphanumeric word (lazer-abcd, lazer-foo-bar).
#
# Excluded from both zones: .beads/ (bd's own export), this script and its
# test (their fixtures are synthetic IDs).

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

# `git grep -P` exits 1 for "no match" but >= 2 for a real failure, e.g. a git
# built without PCRE. Surface that instead of reading it as "no matches".
pcre_grep() {
  local stderr_file rc output
  stderr_file=$(mktemp)
  if output=$(git grep "$@" 2>"$stderr_file"); then
    rc=0
  else
    rc=$?
  fi
  if [ "$rc" -ge 2 ]; then
    echo "bead-id-refs: 'git grep -P' failed (exit $rc) -- this guard requires a git build with PCRE support." >&2
    cat "$stderr_file" >&2
    rm -f "$stderr_file"
    exit 1
  fi
  rm -f "$stderr_file"
  printf '%s' "$output"
}

RE='(?<![a-z0-9-])lazer-[a-z0-9]{3}(?![a-z0-9]|-[a-z0-9])(\.[0-9]+)*'
SELF=(':!scripts/check-bead-id-refs.sh' ':!scripts/test-check-bead-id-refs-logic.sh')

code_raw=$(pcre_grep -n -oP "$RE" -- . ':!.beads' ':!ai' ':!docs' ':!.github' "${SELF[@]}")
docs_raw=$(pcre_grep -n -oP "$RE" -- ai docs .github "${SELF[@]}")

if [ -z "$code_raw" ] && [ -z "$docs_raw" ]; then
  echo "bead-id-refs: ok"
  exit 0
fi

if ! command -v bd >/dev/null 2>&1; then
  echo "bead-id-refs: bd not found, existence lookup skipped"
  exit 0
fi

bead_ids=$(bd list --all --flat --no-pager -n 0 --brief --json 2>/dev/null \
  | grep -oE '^ {4}"id": "[^"]+"' | sed -E 's/^ +"id": "([^"]+)"/\1/' || true)
if [ -z "$bead_ids" ]; then
  echo "bead-id-refs: 'bd list' returned no bead IDs -- cannot verify references, refusing to pass" >&2
  exit 1
fi

exists() { grep -qxF -- "$1" <<<"$bead_ids"; }

problems=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  if exists "${line##*:}"; then
    problems="${problems:+$problems
}$line"
  fi
done <<EOF
$code_raw
EOF
if [ -n "$problems" ]; then
  echo "bead-id-refs: bead-ID reference(s) in code that will rot once the bead closes:" >&2
  echo "$problems" >&2
  echo "Strip the lazer-XXX token -- the context lives in git/PR history instead." >&2
  exit 1
fi

unknown=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  if ! exists "${line##*:}"; then
    unknown="${unknown:+$unknown
}$line"
  fi
done <<EOF
$docs_raw
EOF
if [ -n "$unknown" ]; then
  echo "bead-id-refs: reference(s) to a bead that does not exist (typo or fabricated ID):" >&2
  echo "$unknown" >&2
  exit 1
fi

echo "bead-id-refs: ok"
