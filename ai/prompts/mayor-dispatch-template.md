---
title: Mayor dispatch template
---

# Dispatch template

The mayor reads this file in full before the first dispatch. The rules every
worker follows (command shaping, native tooling, evidence, worktree boundary,
quality gate, commit and PR flow) live in `.claude/agents/worker.md`, which the
harness loads automatically. Never re-paste them into a brief. Never restate
the quality gate here; the brief names it by pointing at worker.md.

Placeholders:

- `<MAYOR_CHECKOUT>`: absolute path of the mayor's checkout.
- `<WORKTREE_ROOT>`: `<MAYOR_CHECKOUT>/ai/worktrees/`. Worker worktrees live
  here on branch `worker/agent-<hex>`, never under `.claude/worktrees/`.
- `<ASSIGNED_WORKTREE>`: the worker's worktree, a child of `<WORKTREE_ROOT>`.
- `<BEAD_ID>`: a full bead id, including any dotted child suffix.

## Agent call

`isolation="worktree"` is REQUIRED. It creates the worktree and pins the
subagent's CWD to its root.

```text
Agent(
    subagent_type="worker",   # loads worker.md
    run_in_background=True,
    isolation="worktree",
    prompt="<brief>",
)
```

Every brief supplies the two paths worker.md's boundary section needs:

```text
Your assigned worktree: <ASSIGNED_WORKTREE>
The mayor checkout: <MAYOR_CHECKOUT>
```

After dispatching, check the mayor checkout with `git status --short --branch`
and `git -C <MAYOR_CHECKOUT> status --porcelain ai/findings/`. A `??` entry
there is a path-resolution leak: preserve it into the worker's worktree before
restoring the mayor checkout, and never use a broad reset.

## Common preamble

Every brief opens with this, then the task:

```text
You are implementing bead <BEAD_ID> in lazer, a planned Kubernetes Gateway
API implementation.

<paste the quoted block from docs/stance.md here, word for word>

Concurrent workers and their write surfaces: <list, or "none">.
Do not edit the mayor checkout. Do not merge PRs. Follow
.claude/agents/worker.md, including its quality gate.

<task context with file:line citations, numbered concrete steps, an explicit
write scope, and the PR body lines "Closes: <full id>" or "Refs: <full id>">
```

The mayor pastes the stance block from `docs/stance.md` itself; this file never
copies its text. Briefs name hot-zone files explicitly, cite recent landings so
the worker does not rediscover them, and carry file:line citations with a
concrete fix sketch. Generic briefs produce generic work.

## Reviewer effort tiering

Dispatch critical-reviewer with `model="haiku"` only when the diff is 50 or
fewer changed lines (`gh pr diff <N> --stat`) AND touches only prose docs
outside `docs/decisions/`, `docs/charter.md` and `docs/stance.md`. Anything
else, including every script, hook, workflow, agent file or ADR change of any
size, keeps the Sonnet default. Both criteria must hold.

```text
Agent(subagent_type="critical-reviewer", model="haiku",
      prompt="Review PR https://github.com/litehop/lazer/pull/<N>")
```

Asking a reviewer to "confirm" a claim does not ask it to re-run anything;
critical-reviewer.md reads first and executes only when reading is insufficient.

## Shape 1: solo bead

One bead, one PR. Sections: bead id and verbatim title; two to four paragraphs
of context with file:line citations; numbered steps; a pointer to worker.md's
quality gate; the PR title `<type>(<scope>): <summary> (<BEAD_ID>)`; the
`Closes:` or `Refs:` line; a return of PR URL, per-step summary and test
deltas under 250 words.

## Shape 2: cluster

Three to twelve beads on a shared surface, one PR, sequenced commits.
Sections: cluster name and source findings; a numbered bead list ordered
smallest cleanup first and biggest correctness fix last, so a failing fix does
not strand the cleanups; commit format `<type>(<scope>): <summary> (<full
bead id>)`; worktree at `<WORKTREE_ROOT>/<cluster-name>-<HEAD_BEAD_ID>`; claim
each bead BEFORE its commit so bd state mirrors history; the gate after each
commit and in full after the last.

The PR title names EVERY full bead id, because "N beads incl." hides ids from
the reader. The PR body carries one `Closes:` line per fully done bead and one
`Refs:` line per partial bead; the tick closes only `Closes:` beads. Return the
PR URL, a one-line summary per bead, and cross-bead unifications spotted.
Disjoint-surface "small-misc" clusters are valid at the tail of a drain; the
binding rule is hot-zone parallelism, not same-surface purity.

## Shape 3: audit

One bead asks for a finding, not a fix. Sections: goal and surface; reference
material (ADRs, recent landings, earlier findings, so the audit reads current
reality); a severity scheme (HIGH, MED, LOW, DEFER); the boundary paths.

1. Write `ai/findings/<YYYY-MM-DD>-<BEAD_ID>-<slug>.md` FIRST, with
   `Bead: <BEAD_ID>` in its first 5 lines. Check both trees with `ls`.
2. File follow-on beads one at a time AFTER the doc lands, appending each id
   to the audit bead's notes, so a watchdog timeout loses nothing.
3. Open a PR carrying the finding with `Refs: <BEAD_ID>`. A later small PR
   that deletes the finding carries `Closes: <BEAD_ID>`.

Return under 400 words with per-finding citations, follow-on ids, severity
counts and a verdict. No durable doc may cite the finding's path: the file is
deleted in the closing PR.

## Shape 4: cluster reviewer

Read-only research between dispatch waves. Sections: the cluster policy
verbatim; in-flight workers and surfaces (recommend nothing that touches
them); the beads filed in the last 35 minutes
(`git log -p --since='35 minutes ago' -- .beads/issues.jsonl`); a per-bead
choice of (A) add to an in-flight cluster, (B) form a new cluster of three or
more on a free surface, (C) solo (correctness, structural, decision-resolved,
cross-cutting), (D) defer; a two-to-three-sentence net recommendation with
timing. Do not change bd state.

## Shape 5: fix a failing CI check on a PR

Sections: the failing check name (the required check is `script-tests`) and
the log lines verbatim; two or three root-cause hypotheses; a worktree at
`<WORKTREE_ROOT>/<branch-name>-fix` on the EXISTING branch; investigation
steps; the choice of (A) surgical fix, (B) medium fix, (C) skip and file a
follow-on bead; verify with worker.md's gate; push to the existing PR branch,
never main. Return under 300 words with root cause, fix and verification. Test
the hypothesis before applying the fix; the log often understates the cause.

## Shape 6: durable doc (ADR, extended-context, dashboard)

One bead asks for a decision recorded or durable context refreshed. Sections:
what is settled and what stays open; source material; the target file AND its
word budget, enforced by `scripts/check-doc-budget.sh`: `docs/decisions/` 400,
`ai/dashboard.md` 400, `ai/extended-context/` 1200. Start a new ADR from
`docs/decisions/_template.md`. Return under 200 words with the paths written
and before/after word counts.

- **Budget the artefact, not the return.** A brief that omits the file's word
  budget returns a doc that grew.
- **Require deletions.** An all-`+` diff is accretion. `Write` the whole file.
- **Words, never lines.** Joining lines satisfies a line budget with zero
  change.
- **No citations into `ai/findings/`.** The file is deleted in its bead's close
  commit. Extract what must survive into `docs/` or a tracked `ai/`
  subfolder; file a bead for what is still open.
- **Only settled material.** An ADR states a decision. Open questions and
  needs-data sections go to beads, named in the brief as out of scope.
- **A judgment call is a valid rationale.** Name the principle applied; do not
  manufacture justification.

## Shape 7: review-fix round

A review left findings on an open PR. Dispatch a FRESH worker
(`isolation="worktree"`) on the EXISTING PR branch, not a `SendMessage` resume:
resuming re-ingests the old transcript cold once the prompt cache expires
(about 5 minutes), so a small fix costs hundreds of thousands of tokens. Resume
is fine inside the warm window. Sections: worktree at
`<WORKTREE_ROOT>/<branch-name>-fix`; exact file:line sites from the review;
"mirror the adjacent pattern"; push to the existing branch; return under 200
words with sites fixed and verification.

## Failure modes this template closes

- **Missing `isolation="worktree"`** leaves the CWD at the repo root.
- **Default compatibility shims.** The stance block must be in every preamble.
- **Same-file races.** List concurrent workers and surfaces.
- **Leaks into the mayor checkout.** The worker.md boundary block is the only
  reliable defence, plus the post-dispatch status check above.
- **Stalled agents lose analysis.** Audit findings go first.
- **Known issues rediscovered.** Name recent landings and prior findings.
- **`gh pr create` bypassing the pre-push hook.** The PreToolUse hook covers it
  like `git push`; the brief still mandates the gate first so failures show
  with context. When the harness refuses a worker's `gh pr create`, the mayor
  opens the PR from the mayor checkout and the worker stops and reports.
- **A worker closes its own bead.** Workers leave beads in_progress; the tick
  closes `Closes:` beads on merge.
- **Merging through a failing check.** Never use `--admin`. Read the log; rerun
  a transient infra flake with `gh run rerun <run-id> --failed`; merge only
  when `script-tests` is green.
- **Unchecked time claims.** Verify against `mergedAt`, commit time or log
  stamps before asserting what predates what.
- **The mayor starts coding.** The four-condition exception in the bootstrap is
  the circuit breaker. Write a better brief.
- **Wall-clock-free timing probes.** A brief asking a worker to reproduce a
  slow-path claim must set a hard time cap and show scaling over geometrically
  growing sizes.
- **Findings leaking into unrelated PRs.** A finding's `Bead:` header names its
  bead; a finding in an unrelated diff is scope creep to catch at review.

The Rust gate gets added to worker.md, and the code-surface rules to Shape 1, once the repo has code.
