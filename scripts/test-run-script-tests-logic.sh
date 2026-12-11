#!/usr/bin/env bash
# Logic test for scripts/run-script-tests.sh: the summary line must agree with the exit status.
# A runner that prints "0 failed" while exiting non-zero hides which script broke the required
# script-tests check. Runs a copy of the runner against a fixture repo of tiny scripts.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
assert() {
  if [ "$2" = 1 ]; then echo "PASS: $1"; PASS=$((PASS + 1)); else echo "FAIL: $1"; FAIL=$((FAIL + 1)); fi
}

new_repo() { # name -> fixture repo with the runner copied in
  local r="$TMP/$1"
  mkdir -p "$r/scripts"
  cp "$HERE/run-script-tests.sh" "$r/scripts/"
  echo "$r"
}
run() { RC=0; OUT="$(bash "$1/scripts/run-script-tests.sh" 2>&1)" || RC=$?; }

r="$(new_repo ok)"
printf '#!/usr/bin/env bash\nexit 0\n' > "$r/scripts/test-a.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$r/scripts/test-b.sh"
run "$r"
assert "all-green fixture exits 0 with '2 passed, 0 failed'" \
  "$([ "$RC" = 0 ] && [[ "$OUT" == *"script-tests: 2 passed, 0 failed"* ]] && echo 1 || echo 0)"

r="$(new_repo bad)"
printf '#!/usr/bin/env bash\nexit 0\n' > "$r/scripts/test-a.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$r/scripts/test-b.sh"
run "$r"
assert "a failing script exits non-zero" "$([ "$RC" != 0 ] && echo 1 || echo 0)"
assert "a failing script is counted as failed and never as '0 failed': the summary must not contradict the exit status" \
  "$([[ "$OUT" == *"script-tests: 1 passed, 1 failed"* ]] && [[ "$OUT" != *"0 failed"* ]] && echo 1 || echo 0)"
assert "the failing script is named so the operator knows which one to rerun" \
  "$([[ "$OUT" == *"failed (xargs rc="*"scripts/test-b.sh"* ]] && echo 1 || echo 0)"

r="$(new_repo misnamed)"
printf '#!/usr/bin/env bash\nexit 0\n' > "$r/scripts/test-a.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$r/scripts/foo-test.sh"
run "$r"
assert "a test-looking script not named test-*.sh fails the runner, so a misnamed test is never silently skipped" \
  "$([ "$RC" != 0 ] && [[ "$OUT" == *"scripts/foo-test.sh"* ]] && echo 1 || echo 0)"

r="$(new_repo nested)"
mkdir -p "$r/scripts/sub"
printf '#!/usr/bin/env bash\nexit 1\n' > "$r/scripts/sub/test-n.sh"
run "$r"
assert "a test added in a scripts/ subdirectory is discovered and its failure fails the runner" \
  "$([ "$RC" != 0 ] && [[ "$OUT" == *"scripts/sub/test-n.sh"* ]] && echo 1 || echo 0)"

echo "---- $PASS passed, $FAIL failed ----"
[ "$FAIL" = 0 ]
