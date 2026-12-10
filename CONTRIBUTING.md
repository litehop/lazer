# Contributing

lazer is pre-alpha and mostly developed by AI agents, with a human operator
making the product and policy calls. It does not have a volunteer
contributor base today. This guide covers what you need if you want to
contribute anyway, as a human or as an agent working in this repo.

## How work is tracked

Every unit of work is a bead, tracked with [beads](https://github.com/gastownhall/beads) (`bd`).

1. Run `bd ready` to see unclaimed work.
2. Run `bd show <id>` to read a bead in full before starting.
3. Run `bd update <id> --claim` to claim it.
4. Once the PR is up, run `bd note <id> "PR #N opened: <url>"`. The bead
   closes when the PR merges.

Do not track work in a separate TODO list, GitHub Projects board, or issue
labels. Beads is the single source of truth.

## Code and doc conventions

Follow [`CLAUDE.md`](CLAUDE.md). It is written for AI agents, but it encodes
the project's actual engineering conventions, so read it even if you are a
human contributor. For docs, follow
[`docs/style-guide.md`](docs/style-guide.md).

## Prose lint

Install [Vale](https://vale.sh) and run `scripts/vale-report.sh` to lint
`README.md`, `CONTRIBUTING.md`, `SECURITY.md`, and `docs/`. It is advisory:
CI posts the report on PRs touching Markdown and never blocks a merge. The
rules, and which house rule each enforces, are in
[`.vale/README.md`](.vale/README.md).

## Opening a pull request

1. Reference the bead ID your PR closes in the PR description.
2. Keep the diff scoped to that bead. Do not bundle unrelated changes.
3. Run the project's tests and lints before opening the PR (see `CLAUDE.md`
   for the commands).
4. Open the PR against `main`.

## Licensing

lazer is licensed under the Apache License 2.0. By contributing, you agree
that your contributions are licensed under the same terms.

## Questions

lazer has a single operator and no public discussion forum. Open a GitHub
issue on this repository for questions. For security reports, follow
[`SECURITY.md`](SECURITY.md) instead.
