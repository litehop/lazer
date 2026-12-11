---
as_of: 2026-12-11
kind: index
---

# Extended Context

Durable project knowledge that a fresh mayor would not infer from the code
alone. Each file is structured like an AI Skill: front matter describing scope,
then a body with the insight. Word budget per file: 1200, enforced by
`scripts/check-doc-budget.sh`.

| File | Contents |
|------|----------|

## Frontmatter convention

Every file in this directory carries YAML frontmatter with two required fields:

```yaml
---
as_of: 2026-12-11
kind: gotchas
---
```

- **`as_of`**: the date the content was last verified accurate, not the date of
  the last edit. A freshness audit reads this one field.
- **`kind`**: one of:
  - `index`: a table of contents (this file).
  - `principles`: a durable decision framework; changes rarely and needs
    operator sign-off.
  - `roadmap`: current state and priorities; changes often, so treat numeric
    claims as dated.
  - `project-state`: founding technical context, constraints and settled
    decisions.
  - `initiative-state`: a snapshot of an in-flight initiative, refreshed as it
    progresses.
  - `gotchas`: non-obvious correctness constraints; the doc as a whole has no
    single freshness moment.
  - `postmortem`: an incident writeup. `as_of` is the incident date, not a
    freshness claim, and the audit skips it.

**Audit workflow:** read `as_of`, then run
`git log --since=<as_of> -- <doc-relevant-paths>` to find landings that could
have obsoleted a claim. A `head_sha` field is deliberately absent: `git log -1
--format="%H" -- <file>` already gives the last-modified SHA.
