#!/usr/bin/env bash
# Logic test for scripts/check-bead-id-refs.sh.
#
# Runs the REAL script against disposable sandbox git repos with a stub `bd`,
# so results never depend on the host tracker. Fixtures use synthetic IDs
# (lazer-aaa existing, lazer-zzz unknown); this file is excluded from the
# guard's own sweep for that reason.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/scripts/check-bead-id-refs.sh"
source "$REPO/scripts/_git-env-guard.sh"

PASS=0
FAIL=0
assert() {
  if [ "$2" = "1" ]; then echo "PASS: $1"; PASS=$(( PASS + 1 )); else echo "FAIL: $1"; FAIL=$(( FAIL + 1 )); fi
}

SANDBOX_ROOT=$(mktemp -d)
trap 'rm -rf "$SANDBOX_ROOT"' EXIT

# Stub bd: `bd list --json` emits $BD_STUB_IDS in bd's 4-space-indented shape;
# unset BD_STUB_IDS makes it fail (bd present but broken).
BD_STUB_DIR="$SANDBOX_ROOT/bd-stub"
mkdir -p "$BD_STUB_DIR"
cat > "$BD_STUB_DIR/bd" <<'STUBEOF'
#!/usr/bin/env bash
[ -n "${BD_STUB_IDS:-}" ] || exit 1
echo '['
for id in $BD_STUB_IDS; do
  printf '  {\n    "id": "%s",\n    "title": "t"\n  },\n' "$id"
done
echo ']'
STUBEOF
chmod +x "$BD_STUB_DIR/bd"

# Minimal PATH without bd: coreutils/git dirs only, for the "bd absent" case.
NOBD_DIR="$SANDBOX_ROOT/nobd-bin"
mkdir -p "$NOBD_DIR"
for t in git bash env grep sed mktemp rm cat dirname head awk tr sort; do
  p=$(command -v "$t") && ln -s "$p" "$NOBD_DIR/$t"
done

# sandbox <name> <path> <content>: one-file repo; echoes the dir.
sandbox() {
  local d="$SANDBOX_ROOT/$1"
  run_git init -q -b main "$d"
  run_git -C "$d" config user.email test@example.com
  run_git -C "$d" config user.name Test
  mkdir -p "$d/$(dirname "$2")"
  printf '%s\n' "$3" > "$d/$2"
  run_git -C "$d" add -A
  run_git -C "$d" commit -q -m snapshot
  echo "$d"
}

# gate <dir> [path-override]: runs the script; sets RC and OUT.
gate() {
  RC=0
  OUT=$(cd "$1" && PATH="${2:-$BD_STUB_DIR:$PATH}" bash "$SCRIPT" 2>&1) || RC=$?
}

export BD_STUB_IDS="lazer-aaa lazer-bbb.1"

d=$(sandbox clean src/main.sh 'echo hello')
gate "$d"
assert "a tree with no bead refs passes, so the gate does not block ordinary commits" "$([ "$RC" = 0 ] && echo 1 || echo 0)"

d=$(sandbox code-live scripts/x.sh '# workaround, see lazer-aaa')
gate "$d"
assert "a live bead ID in code fails: the comment rots once the bead closes" "$([ "$RC" != 0 ] && echo 1 || echo 0)"
assert "the failure names the offending file and token so the author can strip it" \
  "$([[ "$OUT" == *"scripts/x.sh"*"lazer-aaa"* ]] && echo 1 || echo 0)"

d=$(sandbox code-dotted scripts/x.sh '# see lazer-bbb.1')
gate "$d"
assert "a dotted child bead ID in code is caught, not just parent IDs" "$([ "$RC" != 0 ] && echo 1 || echo 0)"

d=$(sandbox code-shape scripts/x.sh '# the lazer-foo-bar profile and lazer-abcd name')
gate "$d"
assert "hyphenated or longer words that merely start like a bead ID do not false-positive" "$([ "$RC" = 0 ] && echo 1 || echo 0)"

d=$(sandbox code-nonexistent scripts/x.sh '# lazer-zzz')
gate "$d"
assert "a bead-shaped token that is not a real bead passes in code (it cannot rot)" "$([ "$RC" = 0 ] && echo 1 || echo 0)"

d=$(sandbox docs-live docs/a.md 'Input for lazer-aaa.')
gate "$d"
assert "docs may cite an existing bead, so decisions can link their tracker issue" "$([ "$RC" = 0 ] && echo 1 || echo 0)"

d=$(sandbox docs-unknown docs/a.md 'Input for lazer-zzz.')
gate "$d"
assert "docs citing an unknown bead fail: a typo or fabricated ID sends readers nowhere" "$([ "$RC" != 0 ] && echo 1 || echo 0)"
assert "the unknown-bead failure names the file" "$([[ "$OUT" == *"docs/a.md"* ]] && echo 1 || echo 0)"

d=$(sandbox beads-export .beads/issues.jsonl '{"id":"lazer-zzz"}')
gate "$d"
assert "the .beads export is not scanned, since it legitimately holds every ID" "$([ "$RC" = 0 ] && echo 1 || echo 0)"

d=$(sandbox no-bd docs/a.md 'Input for lazer-zzz.')
gate "$d" "$NOBD_DIR"
assert "without bd (CI) the existence lookup is skipped and the gate passes instead of false-failing" \
  "$([ "$RC" = 0 ] && [[ "$OUT" == *"skipped"* ]] && echo 1 || echo 0)"

d=$(sandbox bd-broken docs/a.md 'Input for lazer-aaa.')
RC=0; OUT=$(cd "$d" && env -u BD_STUB_IDS PATH="$BD_STUB_DIR:$PATH" bash "$SCRIPT" 2>&1) || RC=$?
assert "a failing bd lookup fails the gate rather than reading as a clean run" "$([ "$RC" != 0 ] && echo 1 || echo 0)"

echo "Results: ${PASS} passed, ${FAIL} failed"
[ "$FAIL" -eq 0 ]
