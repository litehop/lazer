#!/usr/bin/env bash
# Worktree hygiene loop body (60m cron): the mechanical steps that keep
# worker worktrees and branches from piling up, so a routine tick costs no
# orchestrator model turn.
#
# Liveness flags (exactly one is required; main() refuses to run otherwise,
# because every kept step deletes branches or worktrees and dir-existence or
# merge state alone cannot tell a live worker from a stale one):
#   --live-agents <ids>   the mayor's ListAgents set of running worker/agent-*
#                         subagents (comma-separated, normalised; an entry that
#                         is not alphanumeric after stripping agent- /
#                         worker/agent- is refused with exit 2). A live id is
#                         protected unconditionally.
#   --no-live-workers     affirms ListAgents shows zero workers. Mutually
#                         exclusive with --live-agents. It only empties the
#                         live set; merge-state and open-PR guards still apply.
#   --busy-minutes N      (default 30) STEP G/K/L skip a worktree while a process
#                         has its cwd or an open file under it, a command line
#                         names it, or any file under it changed in the last N
#                         minutes (0 disables the mtime check). ListAgents shows
#                         workers "completed" while background jobs still run.
# Any other argument exits 2: a silently ignored flag would run destructive
# steps with the wrong live set.
#
# Kept steps, in the order main() runs them. Letters are inherited from the
# u7s original and deliberately not renumbered; the letters missing here (A, E,
# H, I, M, N) are steps lazer does not have: host-process kills, the tracked
# findings backstop (findings are untracked), the cargo audit, wait-loop and
# sleep reapers, and review-log pruning (the dispatch hook writes no raw logs).
# Likewise absent: VM-disk salvage handling, the free-space exit bit, and
# target/ reclaim.
#   B  `git worktree prune -v` (metadata of already-gone directories).
#   L  reap clean worker/agent-<id> worktrees (fix-round workers) whose branch is
#      a strict ancestor of origin/main, so C can delete the branch.
#   G  reap every non-live ai/worktrees/agent-<id> and temp/review-scratch/*
#      worktree that is clean with HEAD pushed (a remote ref, archive tag, or a
#      closed PR's pull ref) AND reachable from origin/main or an open PR's
#      head; salvage-and-keep dirty or unpushed ones to temp/hygiene-salvage/.
#   C  delete stale worker/agent-* branches. Never touched: a live agent's, one
#      checked out anywhere or with a live worktree dir, one unmerged by
#      patch-id (catches squash merges), or one with an open PR.
#   D  delete non-worker branches whose upstream is gone, via `-d` (refuses
#      unmerged work), with the same live/checked-out/open-PR guards.
#   F  delete origin/worker/agent-<id> branches with no local trace, with the
#      same live and open-PR guards.
#   K  reap clean detached-HEAD verifier worktrees whose HEAD is on origin/main
#      or an open PR's head and whose agent id is not live.
#   J  `bd gc --skip-decay --full --force`, only under --no-live-workers and
#      only when no bd process runs; an unchanged `bd export` hash is verified.
#
# Exit codes: 0 = clean tick (a repo with nothing to reap included); 1 = an
# anomaly for the mayor (a worktree or branch could not be removed, salvage
# failed, `bd gc`/export failed or changed the export); 2 = refusal, no step
# ran. A `git`/`gh` failure inside C, D, F aborts under `set -e` with that
# command's own non-zero status: nothing is deleted without the open-PR set.
#
# DRY_RUN=1 turns every destructive command into a logged no-op via run_cmd().
# `worktree-hygiene.sh __call <fn> [args...]` runs one function (for tests).
set -euo pipefail

REPO_ROOT="${WORKTREE_HYGIENE_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
REPO_SLUG="${LAZER_REPO:-litehop/lazer}"

run_cmd() {
  if [ "${DRY_RUN:-0}" = "1" ]; then
    echo "[dry-run] would run: $*"
  else
    "$@"
  fi
}

# Overridable via the environment only so tests can drive single steps through
# `__call`; main() always overwrites it from the flags.
LIVE_AGENTS="${LIVE_AGENTS:-}"

# Strips whitespace around each comma-separated token and drops empty ones, so
# "a, b" / " a ,b" normalise alike (a leading space would otherwise never match
# the exact ",id," check and under-protect every live worker but the first). A
# leading worker/agent- or agent- is stripped so branch-style ids match bare ids.
normalize_live_agents() {
  local live_agents="$1"
  local out="" tok
  while IFS= read -r tok; do
    tok="${tok#"${tok%%[![:space:]]*}"}"
    tok="${tok%"${tok##*[![:space:]]}"}"
    tok="${tok#worker/agent-}"
    tok="${tok#agent-}"
    [ -n "$tok" ] || continue
    out="${out:+${out},}${tok}"
  done <<< "$(printf '%s' "$live_agents" | tr ',' '\n')"
  printf '%s' "$out"
}

# normalize_live_agents plus validation: a non-alphanumeric id (a typo or a
# path) returns 1 instead of silently protecting nothing.
canonical_live_agents() {
  local tok id out=""
  while IFS= read -r tok; do
    tok="${tok#"${tok%%[![:space:]]*}"}"
    tok="${tok%"${tok##*[![:space:]]}"}"
    [ -n "$tok" ] || continue
    id="${tok#worker/agent-}"
    [ "$id" != "$tok" ] || id="${tok#agent-}"
    if ! [[ "$id" =~ ^[A-Za-z0-9]+$ ]]; then
      echo "worktree-hygiene: refusing to run -- invalid --live-agents entry '$tok' (expected a bare ListAgents agent id, optionally prefixed agent- or worker/agent-)" >&2
      return 1
    fi
    out="${out:+${out},}${id}"
  done <<< "$(printf '%s' "$1" | tr ',' '\n')"
  printf '%s' "$out"
}

# True iff `agent_id` is in the comma-separated live set; empty never matches.
agent_id_is_live() {
  local agent_id="$1" live_agents="$2"
  [ -n "$agent_id" ] || return 1
  live_agents="$(normalize_live_agents "$live_agents")"
  [ -n "$live_agents" ] || return 1
  case ",${live_agents}," in
    *",${agent_id},"*) return 0 ;;
    *) return 1 ;;
  esac
}

# True iff `branch` is worker/agent-<id> with <id> live. A non-worker branch
# never matches, even if its name equals a live entry.
is_live_agent_branch() {
  local branch="$1" live_agents="$2"
  local agent_id="${branch#worker/agent-}"
  [ "$agent_id" != "$branch" ] || return 1
  agent_id_is_live "$agent_id" "$live_agents"
}

# The agent-id suffix of a ai/worktrees/agent-<id> path, or empty. The mayor's
# own checkout has no such suffix and is never a candidate.
agent_id_from_worktree_path() {
  printf '%s' "$1" | { grep -oE 'ai/worktrees/agent-[^/]+$' || true; } | sed -E 's#^ai/worktrees/agent-##'
}

# ---------------------------------------------------------------------------
# STEP B -- worktree metadata.
# ---------------------------------------------------------------------------
step_b_prune_worktrees() {
  echo "worktree-hygiene: STEP B: pruning worktree metadata"
  run_cmd git -C "$REPO_ROOT" worktree prune -v
}

# ---------------------------------------------------------------------------
# Shared guards for STEP C/D/F/G/K/L.
# ---------------------------------------------------------------------------

# Branches checked out in ANY worktree: in-flight workers or the mayor's own
# checkout, never force-deleted.
checked_out_branches() {
  printf '%s' "$1" | awk '/^branch refs\/heads\// {sub("refs/heads/","",$2); print $2}'
}

is_checked_out() {
  local branch="$1" checked_out="$2"
  grep -qxF "$branch" <<<"$checked_out"
}

# True iff `branch` has commits not yet in origin/main by patch-id: still
# unmerged, even if squash-merged (which `git branch --merged` misses).
is_unmerged_by_patch_id() {
  local branch="$1"
  [ -n "$(git -C "$REPO_ROOT" cherry origin/main "$branch" 2>/dev/null)" ]
}

# True iff `branch` is in the newline-separated open-PR head list. patch-id
# alone cannot see an open PR whose commits reached main via another PR, and
# deleting its branch auto-closes it, destroying review state.
has_open_pr() {
  local branch="$1" open_pr_branches="$2"
  [ -n "$branch" ] || return 1
  grep -qxF "$branch" <<<"$open_pr_branches"
}

# All open PRs as "<headRefName> <headRefOid>" lines. --limit sits far above
# gh's default page of 30: a truncated list would make a branch past the cap
# look exactly like a branch with no open PR.
fetch_open_pr_branches() {
  gh pr list -R "$REPO_SLUG" --state open --limit 1000 --json headRefName,headRefOid --jq '.[] | "\(.headRefName) \(.headRefOid)"'
}

# Fetched at most once per run and shared by every destructive step; each step
# returns 1 on a `gh` failure so none deletes against an empty list.
OPEN_PR_BRANCHES=""
OPEN_PR_OIDS=""
OPEN_PR_LOADED=0
load_open_prs() {
  [ "$OPEN_PR_LOADED" = 1 ] && return 0
  local raw
  raw=$(fetch_open_pr_branches) || return 1
  OPEN_PR_BRANCHES=$(printf '%s\n' "$raw" | awk 'NF {print $1}')
  OPEN_PR_OIDS=$(printf '%s\n' "$raw" | awk 'NF > 1 {print $2}')
  OPEN_PR_LOADED=1
}

# True iff `branch` is worker/agent-<id> and ai/worktrees/agent-<id> exists,
# whatever that worktree has checked out (a worker may switch its worktree to a
# scratch branch mid-dispatch, which is_checked_out alone cannot see).
has_live_worktree_dir() {
  local branch="$1" repo_root="$2"
  local agent_id="${branch#worker/agent-}"
  [ "$agent_id" != "$branch" ] && [ -d "$repo_root/ai/worktrees/agent-$agent_id" ]
}

# ---------------------------------------------------------------------------
# STEP C -- stale worker branches, in-flight-safe.
# ---------------------------------------------------------------------------
step_c_stale_worker_branches() {
  run_cmd git -C "$REPO_ROOT" fetch origin main
  local porcelain checked_out branch
  porcelain=$(git -C "$REPO_ROOT" worktree list --porcelain)
  checked_out=$(checked_out_branches "$porcelain")
  load_open_prs || return 1
  while IFS= read -r branch; do
    [ -n "$branch" ] || continue
    case "$branch" in
      worker/agent-*) ;;
      *) continue ;;
    esac
    is_live_agent_branch "$branch" "$LIVE_AGENTS" && continue
    is_checked_out "$branch" "$checked_out" && continue
    is_unmerged_by_patch_id "$branch" && continue
    has_open_pr "$branch" "$OPEN_PR_BRANCHES" && continue
    has_live_worktree_dir "$branch" "$REPO_ROOT" && continue
    echo "worktree-hygiene: STEP C: deleting stale branch $branch"
    run_cmd git -C "$REPO_ROOT" branch -D "$branch"
  done < <(git -C "$REPO_ROOT" for-each-ref --format='%(refname:short)' refs/heads/)
}

# ---------------------------------------------------------------------------
# STEP D -- non-worker branches with a gone upstream.
# ---------------------------------------------------------------------------

# Branch names whose upstream is `[gone]` in `for-each-ref --format='%(refname:short) %(upstream:track)'` output.
gone_upstream_branches() {
  printf '%s' "$1" | awk '$2 == "[gone]" {print $1}'
}

step_d_gone_upstream_branches() {
  local refs branch checked_out rc=0
  load_open_prs || return 1
  refs=$(git -C "$REPO_ROOT" for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads/)
  checked_out=$(checked_out_branches "$(git -C "$REPO_ROOT" worktree list --porcelain)")
  while IFS= read -r branch; do
    [ -n "$branch" ] || continue
    # A merged worker branch's upstream goes [gone] as soon as the merge queue
    # deletes its remote head, which can race ahead of the tick that reaps its
    # worktree; `git branch -d` would refuse and abort the run under set -e.
    is_live_agent_branch "$branch" "$LIVE_AGENTS" && continue
    is_checked_out "$branch" "$checked_out" && continue
    has_open_pr "$branch" "$OPEN_PR_BRANCHES" && continue
    echo "worktree-hygiene: STEP D: deleting gone-upstream branch $branch"
    if ! run_cmd git -C "$REPO_ROOT" branch -d "$branch"; then
      echo "worktree-hygiene: STEP D: $branch is unmerged; keeping it" >&2
      rc=1
    fi
  done < <(gone_upstream_branches "$refs")
  return $rc
}

# ---------------------------------------------------------------------------
# STEP F -- orphaned origin/worker/agent-* branches.
#
# The merge queue deletes a PR's head branch on merge, and STEP C deletes only
# stale LOCAL branches; a crashed worker (before any PR) or a closed-unmerged PR
# leaves a branch only on origin that nothing else revisits.
# ---------------------------------------------------------------------------

# worker/agent-<id> names on origin, via `ls-remote` rather than local refs: a
# crashed worker's branch may have no local ref to iterate.
origin_worker_branches() {
  local repo_root="$1"
  git -C "$repo_root" ls-remote --heads origin 'worker/agent-*' 2>/dev/null | awk '{print $2}' | sed -E 's#^refs/heads/##'
}

step_f_orphaned_origin_branches() {
  local branch
  load_open_prs || return 1
  while IFS= read -r branch; do
    [ -n "$branch" ] || continue
    is_live_agent_branch "$branch" "$LIVE_AGENTS" && continue
    has_open_pr "$branch" "$OPEN_PR_BRANCHES" && continue
    echo "worktree-hygiene: STEP F: deleting origin branch $branch"
    run_cmd git -C "$REPO_ROOT" push origin --delete "$branch"
  done < <(origin_worker_branches "$REPO_ROOT")
}

# ---------------------------------------------------------------------------
# STEP G -- finished worktrees, keyed on worktree liveness, not branch name.
#
# Scope: every ai/worktrees/agent-<id> and temp/review-scratch/<name> whose id
# is not live. STEP C/D skip any branch that is checked out or has a worktree
# dir, so the worktree must go first. Clean with HEAD pushed and reachable from
# origin/main or an open PR: `git worktree remove`, whatever the branch is
# named. Dirty or unpushed: a patch/bundle goes to temp/hygiene-salvage/ and the
# worktree is kept. After removal a non-worker branch is deleted unless an open
# PR matches its name, upstream, or HEAD's sha; worker/agent-* branches are left
# to STEP C.
# ---------------------------------------------------------------------------

# STEP F deletes a closed-unmerged PR's origin branch, after which HEAD is on no
# remote ref; GitHub still holds its commits at refs/pull/<N>/head, so a HEAD
# reachable from a non-open PR's pull-ref tip counts as pushed too.
PULL_REF_TIPS=""
PULL_REF_TIPS_LOADED=0
load_pull_ref_tips() {
  [ "$PULL_REF_TIPS_LOADED" = 1 ] && return 0
  PULL_REF_TIPS=$(git -C "$REPO_ROOT" ls-remote origin 'refs/pull/*/head' 2>/dev/null | awk '{print $1}' || true)
  PULL_REF_TIPS_LOADED=1
}

# True iff `sha` equals or is an ancestor of a non-open PR's pull-ref tip. Open
# PRs are excluded: their review state lives on the branch. A tip missing
# locally fails the ancestry check, so the worktree is kept.
reachable_from_closed_pr() {
  local sha="$1" tips
  tips=$(grep -vxFf <(printf '%s\n' "$OPEN_PR_OIDS") <<<"$PULL_REF_TIPS" |
    git -C "$REPO_ROOT" cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null |
    awk '$2 == "commit" {print "^" $1}' || true)
  [ -n "$tips" ] || return 1
  # rev-list prints `sha` only if no tip reaches it; a git failure must read as
  # "not reachable", never as empty output.
  local outside
  outside=$({ echo "$sha"; echo "$tips"; } | git -C "$REPO_ROOT" rev-list -n1 --stdin 2>/dev/null) || return 1
  [ -z "$outside" ]
}

# STEP G's worktrees as "<path><TAB><id>" lines.
reapable_worktree_scope() {
  local path id
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    id=$(agent_id_from_worktree_path "$path" || true)
    case "$path" in
      */temp/review-scratch/*) id="${path##*/}" ;;
    esac
    [ -n "$id" ] || continue
    printf '%s\t%s\n' "$path" "$id"
  done < <(git -C "$REPO_ROOT" worktree list --porcelain | awk '/^worktree / {print substr($0, 10)}')
}

# Saves what exists only in `path` (tracked changes as a patch, untracked files
# as a tar, commits on no remote as a bundle) under temp/hygiene-salvage/, so it
# survives even if the kept worktree is later deleted by hand.
salvage_worktree() {
  local path="$1" id="$2" dir stamp out tmp rc=0 ok
  dir="$REPO_ROOT/temp/hygiene-salvage"
  stamp="$(date -u +%Y%m%dT%H%M%SZ)-$(git -C "$path" rev-parse --short HEAD 2>/dev/null || echo nohead)"
  mkdir -p "$dir" || return 1
  if [ -n "$(git -C "$path" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    out="$dir/$id-$stamp.patch"
    ok=0
    if [ ! -e "$out" ]; then
      if git -C "$path" diff --binary HEAD >"$out" 2>/dev/null; then ok=1; else rm -f "$out"; fi
    else
      tmp="$out.cmp.$$"
      if git -C "$path" diff --binary HEAD >"$tmp" 2>/dev/null && cmp -s "$tmp" "$out"; then ok=1; fi
      rm -f "$tmp"
    fi
    if [ "$ok" = 1 ]; then
      echo "worktree-hygiene: STEP G SALVAGE: $path has uncommitted changes; patch saved to $out; worktree kept" >&2
    else
      echo "worktree-hygiene: STEP G SALVAGE FAILED: could not write patch $out for $path; worktree kept" >&2
      rc=1
    fi
  fi
  if [ -n "$(git -C "$path" ls-files --others --exclude-standard 2>/dev/null)" ]; then
    out="$dir/$id-$stamp-untracked.tar"
    ok=0
    if [ ! -e "$out" ]; then
      if git -C "$path" ls-files --others --exclude-standard -z 2>/dev/null | tar -C "$path" --null -T - -cf "$out" 2>/dev/null; then
        ok=1
      else
        rm -f "$out"
      fi
    fi
    if [ "$ok" = 1 ]; then
      echo "worktree-hygiene: STEP G SALVAGE: $path has untracked files; archive saved to $out; worktree kept" >&2
    else
      echo "worktree-hygiene: STEP G SALVAGE FAILED: could not write untracked archive $out for $path; worktree kept" >&2
      rc=1
    fi
  fi
  if [ -n "$(git -C "$path" rev-list HEAD --not --remotes 2>/dev/null)" ]; then
    out="$dir/$id-$stamp.bundle"
    ok=0
    if [ -e "$out" ]; then
      git -C "$path" bundle verify "$out" >/dev/null 2>&1 && ok=1
    elif git -C "$path" bundle create "$out" HEAD --not --remotes >/dev/null 2>&1; then
      ok=1
    else
      rm -f "$out"
    fi
    if [ "$ok" = 1 ]; then
      echo "worktree-hygiene: STEP G SALVAGE: $path has commits on no remote; bundle saved to $out; worktree kept" >&2
    else
      echo "worktree-hygiene: STEP G SALVAGE FAILED: could not write bundle $out for $path; worktree kept" >&2
      rc=1
    fi
  fi
  return "$rc"
}

# Minutes of quiet required of a worktree before STEP L/G/K may touch it; 0
# disables the mtime check. main() resets this from --busy-minutes.
BUSY_MINUTES="${BUSY_MINUTES:-30}"

# One `lsof` listing of every open path (cwd included) per step: it costs
# seconds, so all worktrees a step examines share it.
refresh_busy_snapshot() {
  BUSY_LSOF=$(lsof -n -Fn 2>/dev/null | grep '^n' || true)
  BUSY_LSOF_TAKEN=1
}

# Exit 0 (and print why) iff something may still be using `path`: a process has
# its cwd or an open file under it, a command line names it, or a file under it
# changed in the last BUSY_MINUTES.
worktree_busy() {
  local path="$1" hit
  [ -n "${BUSY_LSOF_TAKEN:-}" ] || refresh_busy_snapshot
  if [ -z "$BUSY_LSOF" ]; then
    echo "lsof listed no open files, so use of the worktree cannot be ruled out"
    return 0
  fi
  hit=$(printf '%s\n' "$BUSY_LSOF" | awk -v p="$path" '{ f = substr($0, 2); if (f == p || index(f, p "/") == 1) { print f; exit } }' || true)
  if [ -n "$hit" ]; then
    echo "a process has $hit open (cwd or file)"
    return 0
  fi
  worktree_busy_cheap "$path"
}

# The ps + mtime half of worktree_busy, cheap enough to re-run right before each
# destructive operation, after slow steps (a salvage copy) have run.
worktree_busy_cheap() {
  local path="$1" hit
  # git reports the canonical /private/var/... on macOS while a command line may
  # carry the /var/... symlink form, so match both.
  hit=$(ps -axww -o pid=,command= 2>/dev/null | BUSY_PATH="$path" BUSY_ALT="${path#/private}" awk \
    'index($0, "worktree-hygiene.sh") == 0 && (index($0, ENVIRON["BUSY_PATH"]) || index($0, ENVIRON["BUSY_ALT"])) { print $1; exit }' || true)
  if [ -n "$hit" ]; then
    echo "pid $hit has the worktree path on its command line"
    return 0
  fi
  if [ "$BUSY_MINUTES" -gt 0 ]; then
    hit=$(find "$path" -mmin "-$BUSY_MINUTES" -print -quit 2>/dev/null || true)
    if [ -n "$hit" ]; then
      echo "$hit was modified within the last $BUSY_MINUTES minutes"
      return 0
    fi
  fi
  return 1
}

# Logs and returns 0 iff `path` is busy; callers skip the worktree entirely.
skip_if_busy() {
  local why
  why=$(worktree_busy "$1") || return 1
  echo "worktree-hygiene: $2 BUSY: $1 is in use ($why); skipping it entirely" >&2
  return 0
}

# skip_if_busy for the moment just before a destructive operation.
skip_if_busy_now() {
  local why
  why=$(worktree_busy_cheap "$1") || return 1
  echo "worktree-hygiene: $2 BUSY: $1 became busy ($why) before $3; keeping it" >&2
  return 0
}

# `git worktree remove` silently deletes gitignored files, and temp/* is
# ignored. Everything under <path>/temp except temp/research (re-fetchable
# caches) is copied to temp/hygiene-salvage/<id>-<stamp>-temp/ first. Returns 1
# if the copy failed; the caller must then keep the worktree.
salvage_ignored_temp() {
  local path="$1" id="$2" dest stamp
  [ -d "$path/temp" ] || return 0
  [ -n "$(find "$path/temp" -path "$path/temp/research" -prune -o \( -type f -o -type l \) -print -quit 2>/dev/null)" ] || return 0
  stamp="$(date -u +%Y%m%dT%H%M%SZ)-$(git -C "$path" rev-parse --short HEAD 2>/dev/null || echo nohead)"
  dest="$REPO_ROOT/temp/hygiene-salvage/$id-$stamp-temp"
  if ! { mkdir -p "$REPO_ROOT/temp/hygiene-salvage" && mkdir "$dest"; } 2>/dev/null; then
    echo "worktree-hygiene: SALVAGE FAILED: cannot create $dest for $path/temp; worktree kept" >&2
    return 1
  fi
  if (
    set -o pipefail
    tar -C "$path/temp" --exclude=./research -cf - . | tar -C "$dest" -xf -
  ) 2>/dev/null; then
    echo "worktree-hygiene: SALVAGE: copied ignored files of $path/temp (all but research/) to $dest" >&2
  else
    rm -rf "$dest"
    echo "worktree-hygiene: SALVAGE FAILED: could not copy $path/temp to $dest; worktree kept" >&2
    return 1
  fi
}

# True iff `sha` is contained in a remote-tracking ref or an archive/* tag.
worktree_head_preserved() {
  [ -z "$(git -C "$REPO_ROOT" rev-list "$1" --not --remotes --tags='archive/*' 2>/dev/null)" ]
}

# True iff `sha` is an ancestor of origin/main or of an open PR's head: the
# commits survive there. Stricter than "on some remote ref", which would reap a
# worktree whose only copy is an abandoned pushed branch.
head_reachable_from_main_or_open_pr() {
  local sha="$1" oid
  git -C "$REPO_ROOT" merge-base --is-ancestor "$sha" origin/main 2>/dev/null && return 0
  while IFS= read -r oid; do
    [ -n "$oid" ] || continue
    git -C "$REPO_ROOT" merge-base --is-ancestor "$sha" "$oid" 2>/dev/null && return 0
  done <<<"$OPEN_PR_OIDS"
  return 1
}

# True iff the worktree is stopped mid-rebase/merge/cherry-pick. Such a worktree
# reads as a detached HEAD, and removing it destroys operation state no ref
# preserves.
worktree_op_in_progress() {
  local path="$1" marker gitpath
  for marker in rebase-merge rebase-apply CHERRY_PICK_HEAD MERGE_HEAD; do
    gitpath=$(git -C "$path" rev-parse --path-format=absolute --git-path "$marker" 2>/dev/null) || return 0
    [ -e "$gitpath" ] && return 0
  done
  return 1
}

step_g_fix_round_worktrees() {
  local path agent_id branch upstream rc=0 sha remotes_fresh=1
  load_open_prs || return 1
  load_pull_ref_tips
  # Remote-tracking refs may name commits origin has since deleted; "HEAD is on a
  # remote" is only trusted after a successful prune-fetch.
  if ! run_cmd git -C "$REPO_ROOT" fetch --prune origin; then
    echo "worktree-hygiene: STEP G WARNING: git fetch --prune origin failed; remote refs may be stale, so no worktree is removed this run" >&2
    remotes_fresh=0
  fi
  refresh_busy_snapshot
  while IFS=$'\t' read -r path agent_id; do
    [ -n "$path" ] || continue
    agent_id_is_live "$agent_id" "$LIVE_AGENTS" && continue
    skip_if_busy "$path" "STEP G" && continue
    branch=$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    sha=$(git -C "$path" rev-parse HEAD 2>/dev/null || true)
    if [ -z "$sha" ]; then
      echo "worktree-hygiene: STEP G: cannot read HEAD of $path; keeping it" >&2
    elif worktree_op_in_progress "$path"; then
      echo "worktree-hygiene: STEP G: $path is mid rebase/merge/cherry-pick; keeping it" >&2
    elif [ -n "$(git -C "$path" status --porcelain --untracked-files=no 2>/dev/null)" ] ||
      { ! worktree_head_preserved "$sha" && ! reachable_from_closed_pr "$sha"; }; then
      salvage_worktree "$path" "$agent_id" || rc=1
    elif [ "$remotes_fresh" != 1 ]; then
      echo "worktree-hygiene: STEP G: $path not removed (remote refs unverified); keeping it" >&2
    elif ! head_reachable_from_main_or_open_pr "$sha" && ! reachable_from_closed_pr "$sha"; then
      echo "worktree-hygiene: STEP G: $path HEAD $sha is pushed but not reachable from origin/main or an open PR; keeping it" >&2
    elif ! salvage_ignored_temp "$path" "$agent_id"; then
      rc=1
    elif skip_if_busy_now "$path" "STEP G" "removal"; then
      :
    else
      echo "worktree-hygiene: STEP G: removing worktree $path (branch ${branch:-detached}, HEAD $sha is preserved remotely)"
      if run_cmd git -C "$REPO_ROOT" worktree remove "$path"; then
        # worker/agent-* branches are left to STEP C's merge and open-PR rules.
        case "$branch" in
          ""|HEAD|worker/agent-*) ;;
          *)
            upstream=$(git -C "$REPO_ROOT" rev-parse --abbrev-ref "$branch@{upstream}" 2>/dev/null || true)
            if has_open_pr "$branch" "$OPEN_PR_BRANCHES" || has_open_pr "$sha" "$OPEN_PR_OIDS" ||
              { [ -n "$upstream" ] && has_open_pr "${upstream#*/}" "$OPEN_PR_BRANCHES"; }; then
              echo "worktree-hygiene: STEP G: keeping branch $branch (open PR)"
            elif ! run_cmd git -C "$REPO_ROOT" branch -D "$branch"; then
              echo "worktree-hygiene: STEP G removed $path but could not delete branch $branch" >&2
              rc=1
            fi
            ;;
        esac
      else
        echo "worktree-hygiene: STEP G could not remove $path (locked or untracked files?); keeping it" >&2
        rc=1
      fi
    fi
  done < <(reapable_worktree_scope)
  return "$rc"
}

# ---------------------------------------------------------------------------
# STEP K -- finished verifier worktrees on a detached HEAD.
#
# A verifier checks out a PR head with `git checkout --detach FETCH_HEAD`, so its
# worktree has no branch: STEP C/D never see it and STEP G skips it. Reaped once
# the agent id is not live, there are no tracked changes, and HEAD is an ancestor
# of origin/main or an open PR's head. `git worktree remove` is never forced, so
# untracked files keep a worktree (reported, exit 1).
# ---------------------------------------------------------------------------
step_k_detached_verifier_worktrees() {
  local path agent_id sha rc=0
  load_open_prs || return 1
  refresh_busy_snapshot
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    agent_id=$(agent_id_from_worktree_path "$path" || true)
    [ -n "$agent_id" ] || continue
    agent_id_is_live "$agent_id" "$LIVE_AGENTS" && continue
    [ "$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null || true)" = HEAD ] || continue
    worktree_op_in_progress "$path" && continue
    [ -z "$(git -C "$path" status --porcelain --untracked-files=no 2>/dev/null)" ] || continue
    sha=$(git -C "$path" rev-parse HEAD 2>/dev/null) || continue
    head_reachable_from_main_or_open_pr "$sha" || continue
    skip_if_busy "$path" "STEP K" && continue
    salvage_ignored_temp "$path" "$agent_id" || { rc=1; continue; }
    skip_if_busy_now "$path" "STEP K" "removal" && continue
    echo "worktree-hygiene: STEP K: removing detached-HEAD worktree $path (HEAD $sha reachable from origin/main or an open PR)"
    if ! run_cmd git -C "$REPO_ROOT" worktree remove "$path"; then
      echo "worktree-hygiene: STEP K could not remove $path (locked or untracked files?); keeping it" >&2
      rc=1
    fi
  done < <(git -C "$REPO_ROOT" worktree list --porcelain | awk '/^worktree / {print $2}')
  return "$rc"
}

# ---------------------------------------------------------------------------
# STEP J -- guarded bd Dolt GC.
# The embedded Dolt store bloats and every bd read slows with it. The store is
# single-writer, so GC runs only when no worker can be writing
# (--no-live-workers) and no bd process is running. The issue export is hashed
# before and after; a difference is an anomaly (exit 1) and both tmpfiles are
# kept. Runs after the destructive steps so a GC failure cannot block them.
# ---------------------------------------------------------------------------
BD="${HYGIENE_BD:-bd}"

bd_store_kb() {
  du -sk "$REPO_ROOT/.beads/embeddeddolt" 2>/dev/null | awk '{print $1}'
}

step_j_bd_gc() {
  if [ -n "$(normalize_live_agents "${LIVE_AGENTS:-}")" ]; then
    echo "worktree-hygiene: STEP J: skipped -- live workers (--live-agents) may be writing to the bd store"
    return 0
  fi
  if ! command -v pgrep >/dev/null 2>&1; then
    echo "worktree-hygiene: STEP J: skipped -- pgrep not found, cannot tell whether a bd process is running"
    return 0
  fi
  local running prc=0
  running=$(pgrep -x bd 2>/dev/null) || prc=$?
  if [ "$prc" -gt 1 ]; then
    echo "worktree-hygiene: STEP J: skipped -- pgrep failed (rc $prc), cannot tell whether a bd process is running"
    return 0
  fi
  if [ -n "$running" ]; then
    echo "worktree-hygiene: STEP J: skipped -- a bd process is running (pid $(echo $running)); the embedded Dolt store is single-writer"
    return 0
  fi
  local state="${HYGIENE_GC_STATE:-$REPO_ROOT/temp/hygiene-bd-gc-post-kb}" last_kb cur_kb
  last_kb=$(cat "$state" 2>/dev/null || true)
  cur_kb=$(bd_store_kb)
  if [[ "$last_kb" =~ ^[0-9]+$ ]] && [[ "$cur_kb" =~ ^[0-9]+$ ]] && [ "$cur_kb" -lt $(( last_kb * 2 )) ]; then
    echo "worktree-hygiene: STEP J: skipped -- store ${cur_kb}K is below 2x the last post-GC size (${last_kb}K); a GC with little garbage grows the store"
    return 0
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    echo "[dry-run] would run: bd gc --skip-decay --full --force"
    return 0
  fi
  local before after before_kb after_kb tmp_before tmp_after
  tmp_before=$(mktemp "${TMPDIR:-/tmp}/hygiene-bd-export-before.XXXXXX")
  tmp_after=$(mktemp "${TMPDIR:-/tmp}/hygiene-bd-export-after.XXXXXX")
  if ! "$BD" -C "$REPO_ROOT" export -o "$tmp_before" >/dev/null 2>&1; then
    echo "worktree-hygiene: STEP J WARNING: pre-GC 'bd export' failed; GC not run (cannot verify it) -- investigate ($tmp_before)" >&2
    return 1
  fi
  before=$(shasum -a 256 < "$tmp_before" | awk '{print $1}')
  before_kb=$(bd_store_kb)
  if ! "$BD" -C "$REPO_ROOT" gc --skip-decay --full --force >/dev/null 2>&1; then
    echo "worktree-hygiene: STEP J WARNING: 'bd gc' failed -- investigate (store may be mid-GC)" >&2
    rm -f "$tmp_before" "$tmp_after"
    return 1
  fi
  after_kb=$(bd_store_kb)
  if ! "$BD" -C "$REPO_ROOT" export -o "$tmp_after" >/dev/null 2>&1; then
    echo "worktree-hygiene: STEP J ALERT: post-GC 'bd export' failed; GC result unverified -- investigate (pre-GC export: $tmp_before)" >&2
    return 1
  fi
  after=$(shasum -a 256 < "$tmp_after" | awk '{print $1}')
  if [ "$before" != "$after" ]; then
    echo "worktree-hygiene: STEP J ALERT: bd export changed across GC: before=$before ($tmp_before) after=$after ($tmp_after) -- investigate" >&2
    return 1
  fi
  rm -f "$tmp_before" "$tmp_after"
  if [[ "$after_kb" =~ ^[0-9]+$ ]]; then
    mkdir -p "$(dirname "$state")"
    echo "$after_kb" > "$state"
  fi
  echo "worktree-hygiene: STEP J: bd gc ok, export unchanged (sha256 $before); store ${before_kb:-?}K -> ${after_kb:-?}K"
}

# ---------------------------------------------------------------------------
# STEP L -- merged fix-round worktrees on their own worker/agent-<id> branch.
#
# A fix-round worker gets its own worker/agent-<id> branch but pushes via
# HEAD:<pr-branch>, so that branch never has a PR; STEP C skips it while it is
# checked out. Runs before STEP C so C deletes the branch in the same run.
# Reaped once the agent id is not live, the tree is clean (tracked and
# untracked), no open PR names the branch or its HEAD, nothing is mid
# rebase/merge, and the branch is a strict ancestor of origin/main. Ancestor
# only: squash-merged commits are not detected and stay for STEP G or the mayor.
# A branch AT origin/main is kept -- it is indistinguishable from a worker that
# was just spawned.
# ---------------------------------------------------------------------------
step_l_merged_fix_round_worktrees() {
  local path agent_id branch tip main_tip rc=0
  run_cmd git -C "$REPO_ROOT" fetch origin main || true
  load_open_prs || return 1
  refresh_busy_snapshot
  main_tip=$(git -C "$REPO_ROOT" rev-parse --verify -q origin/main) || return 0
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    agent_id=$(agent_id_from_worktree_path "$path" || true)
    [ -n "$agent_id" ] || continue
    agent_id_is_live "$agent_id" "$LIVE_AGENTS" && continue
    branch=$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    case "$branch" in
      worker/agent-*) ;;
      *) continue ;;
    esac
    is_live_agent_branch "$branch" "$LIVE_AGENTS" && continue
    has_open_pr "$branch" "$OPEN_PR_BRANCHES" && continue
    worktree_op_in_progress "$path" && continue
    [ -z "$(git -C "$path" status --porcelain 2>/dev/null)" ] || continue
    skip_if_busy "$path" "STEP L" && continue
    tip=$(git -C "$path" rev-parse HEAD 2>/dev/null) || continue
    [ "$tip" != "$main_tip" ] || continue
    has_open_pr "$tip" "$OPEN_PR_OIDS" && continue
    git -C "$REPO_ROOT" merge-base --is-ancestor "$tip" "$main_tip" 2>/dev/null || continue
    salvage_ignored_temp "$path" "$agent_id" || { rc=1; continue; }
    skip_if_busy_now "$path" "STEP L" "removal" && continue
    echo "worktree-hygiene: STEP L: removing merged fix-round worktree $path (branch $branch is an ancestor of origin/main)"
    if ! run_cmd git -C "$REPO_ROOT" worktree remove "$path"; then
      echo "worktree-hygiene: STEP L could not remove $path (locked?); keeping it" >&2
      rc=1
    fi
  done < <(git -C "$REPO_ROOT" worktree list --porcelain | awk '/^worktree / {print $2}')
  return "$rc"
}

main() {
  local live_agents_provided=0 no_live_workers=0
  BUSY_MINUTES=30
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --busy-minutes)
        [ "$#" -ge 2 ] || { echo "worktree-hygiene: --busy-minutes requires a value" >&2; exit 2; }
        BUSY_MINUTES="$2"
        shift 2
        ;;
      --live-agents)
        [ "$#" -ge 2 ] || { echo "worktree-hygiene: --live-agents requires a value" >&2; exit 2; }
        LIVE_AGENTS="$2"
        live_agents_provided=1
        shift 2
        ;;
      --live-agents=*)
        LIVE_AGENTS="${1#--live-agents=}"
        live_agents_provided=1
        shift
        ;;
      --no-live-workers)
        no_live_workers=1
        shift
        ;;
      *)
        echo "worktree-hygiene: refusing to run -- unknown argument '$1'" >&2
        exit 2
        ;;
    esac
  done

  if ! [[ "$BUSY_MINUTES" =~ ^[0-9]+$ ]]; then
    echo "worktree-hygiene: refusing to run -- --busy-minutes needs a non-negative integer, got '$BUSY_MINUTES'." >&2
    exit 2
  fi

  # Each flag is a different affirmative claim about the live set (a specific
  # non-empty set vs. affirmatively empty); both leaves no way to tell which.
  if [ "$live_agents_provided" -eq 1 ] && [ "$no_live_workers" -eq 1 ]; then
    echo "worktree-hygiene: refusing to run -- --live-agents and --no-live-workers are mutually exclusive. Pass --live-agents <ids> when ListAgents shows running workers, or --no-live-workers when it shows zero -- never both." >&2
    exit 2
  fi

  if [ "$no_live_workers" -eq 1 ]; then
    LIVE_AGENTS=""
  # Fail-safe, not a default: the destructive steps cannot guess "none are live"
  # or "all are live". An empty or whitespace-only --live-agents value is
  # indistinguishable from a forgotten flag and refuses too; --no-live-workers is
  # the only way to declare zero live workers.
  elif [ "$live_agents_provided" -ne 1 ] || [ -z "$(normalize_live_agents "$LIVE_AGENTS")" ]; then
    echo "worktree-hygiene: refusing to run -- --live-agents <comma-separated-agent-ids> (non-empty after trimming whitespace) or --no-live-workers is required. Without one there is no way to tell a live worker's branch/worktree apart from a stale one, and the steps are destructive." >&2
    exit 2
  else
    LIVE_AGENTS="$(canonical_live_agents "$LIVE_AGENTS")" || exit 2
  fi

  local rc=0
  step_b_prune_worktrees
  step_l_merged_fix_round_worktrees || rc=1
  step_g_fix_round_worktrees || rc=1
  step_c_stale_worker_branches
  step_d_gone_upstream_branches || rc=1
  step_f_orphaned_origin_branches
  step_k_detached_verifier_worktrees || rc=1
  step_j_bd_gc || rc=1
  exit "$rc"
}

if [[ "${BASH_SOURCE[0]:-$0}" == "${0}" ]]; then
  if [ "${1:-}" = "__call" ]; then
    shift
    "$@"
  else
    main "$@"
  fi
fi
