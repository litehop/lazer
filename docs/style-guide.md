# Docs Style Guide

Governs future docs written for people — README, charter, design drafts,
decisions, and install or operator guides for lazer. It does not require
rewriting docs that already exist; apply it going forward and whenever an
existing doc is next substantially edited.

Base: [Google's developer documentation style guide](https://developers.google.com/style).
This distills the subset that matters for a small infra project into
lazer's own voice.

Agents read and maintain these docs at least as much as humans do.
Machine-parseable structure — fenced code blocks, numbered steps,
consistent headings — is required here: it is what lets an agent parse
and safely edit a doc without misreading its structure.

## Rules

1. **Second person.** Write "you attach the HTTPRoute to the Gateway,"
   not "the operator attaches the HTTPRoute" or "developers can attach."
2. **Active voice.** "lazer terminates the TLS connection," not "the TLS
   connection is terminated by lazer."
3. **Present tense.** Describe what the system does now, not what it
   will or would do. Reserve "will" for ADR consequences, not
   how-to docs.
4. **Short, single-purpose sentences.** One claim per sentence. Split compound
   sentences joined by "and" or "which" when each half is a complete sentence.
5. **One term per concept, everywhere.** Pick a single name for each
   thing — e.g. "backend," not "upstream," "endpoint," and "target"
   interchangeably — and use it in every doc.
6. **Fence every code and CLI example, with a language tag.** Never
   inline a command or config snippet in prose; use ` ```bash `,
   ` ```yaml `, or ` ```rust ` as appropriate.
7. **Numbered lists for procedures.** Any sequence a reader executes
   step by step is a numbered list, never narrative prose.
8. **Consistent heading hierarchy.** Do not skip levels (no `####`
   directly under `##`). A heading's children sit exactly one level
   down.
9. **Prescriptive phrasing.** "Install the Gateway API CRDs before
   creating a Gateway," not "some operators install the CRDs first."
10. **No minimizing words.** Avoid "just," "simply," "easily," and
    "obviously" when describing a step — if it needed documenting, it
    wasn't trivial to the reader. (The adverbial "just" meaning "only,"
    as in "returns just the listener status," is fine; the ban targets
    minimizing a step's difficulty, not the word itself.)
11. **Depart from any rule above when it makes a doc clearer.** These are
    defaults that judgment overrides, and the Vale lint is advisory.
