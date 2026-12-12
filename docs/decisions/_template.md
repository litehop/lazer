---
as_of: YYYY-MM-DD
kind: decision
status: proposed
---

# <The thing chosen, stated plainly>

## Context

What forced a choice. Two or three sentences. State the constraint that exists
now, not how the project arrived at it; git already records that.

## Decision

What was chosen, in present tense, specific enough to act on. If several
components each got a different answer, one bullet each.

## Rationale

The evidence that decided it: numbers, measurements, file references. If a
sentence argues rather than measures, cut it. Where nothing was measured, say
the decision was a judgment call and name the principle it applied.

## Consequences

What is true now that was not before, and what this forecloses. Three or four
bullets. A bullet that restates the Decision in other words is not a
consequence.

---

**Budget: 400 words**, enforced by `scripts/check-doc-budget.sh` (words, not
lines). `status` is one of `proposed`, `accepted`, `superseded`, `deprecated`.
A superseded ADR links forward to its replacement, and the replacement links
back. Delete this footer.
