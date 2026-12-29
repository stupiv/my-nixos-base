---
name: repository-maintenance
description: Use when making changes, updating documentation, or opening pull requests in stupiv/my-nixos-base.
---

# Repository maintenance

## Documentation boundaries

- Human-facing explanations, configuration examples, architecture, and operational contracts belong in `docs/`.
- Reusable agent procedures belong in `skills/`, with one `SKILL.md` per skill.
- Do not create or retain `AGENTS.md` files.
- Keep the root `README.md` as a concise entry point linking to the documentation index.
- Organize documentation by topic and reader task, not by mirroring every source directory.
- Give each substantial documentation section a `README.md` index. Put focused reusable subjects in nearby Markdown modules and link between them.
- Keep one canonical explanation for each technical contract. Skills should link to that document rather than copy its reference details.
- Update the relevant document when implementation behavior, required options, defaults, or operational assumptions change. Keep all links valid when reorganizing pages.

The documentation map and canonical pages are listed in [docs/README.md](../../docs/README.md).

## Change workflow

1. Inspect the current implementation, relevant documentation, and recent history before editing.
2. Create or reuse a feature branch from the latest `main`; never commit directly to `main`.
3. Make the smallest set of changes that fully addresses the request. Avoid unrelated cleanup.
4. Add no code comments unless explicitly requested.
5. Prefer well-maintained libraries/crates, then well-maintained CLI tools; implement functionality from scratch only when those are unsuitable.
6. Run focused formatting, evaluation, and tests available for the changed components. Do not add GitHub Actions unless requested.
7. Review the complete diff, verify documentation links and directory indexes, and check that no `AGENTS.md` files remain.
8. Before reporting a pull request, make it mergeable, update the root `README.md` and relevant docs, and create missing documentation index files.
9. Open or update a pull request rather than leaving work only on a branch. Keep the PR focused and state validation and known limitations.

Do not merge a pull request unless explicitly asked. When reporting implementation or debugging work, explain the underlying reason as well as the result.
