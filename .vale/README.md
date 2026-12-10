# Vale rules

Advisory prose lint: `scripts/vale-report.sh`. Neither the script nor CI
fails on alerts. Config is `.vale.ini`; `.vale/styles/lazer/` is ours, the
rest is fetched by `vale sync`.

## House rule to Vale rule

| House rule | Vale |
|---|---|
| Docs style guide 10: no minimizing words | `lazer.Minimizing` (warning) |
| CLAUDE.md 16: no narration ("this session") | `lazer.Narration` (warning) |
| Style guide 3: "will" only in ADRs | `Google.Will`, off in `docs/decisions/` |
| CLAUDE.md 11: follow corpus (Oxford comma used in most lists) | `Google.OxfordComma` |
| Concise, no filler (CLAUDE.md 2, 16) | `ai-tells.*` hints, `Vale.Spelling`/`Terms` with `accept.txt` |
| Active voice, second person, fenced code, heading levels, hard-wrap, answer first, one term per concept | Not lintable here (judgment, or markdown structure) |

Disabled because they contradict the corpus or are noise on technical
prose: contractions, em dashes, semicolons, colons, parentheses, acronyms,
passive, `e.g.`, units, headings case, "we"/"I", `ai-tells` rules that fire
on project vocabulary (surface, shape, ship, mint, carry). Each has a
one-line reason in `.vale.ini`.

Fix a false positive by adding the term to
`.vale/styles/config/vocabularies/lazer/accept.txt`, never by weakening a
`lazer/` rule.
