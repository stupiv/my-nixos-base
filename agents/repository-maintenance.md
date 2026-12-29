---
name: repository-maintenance
description: Use when making changes, updating contributor references, or opening pull requests in stupiv/my-nixos-base.
---

# Repository maintenance

## Guidance structure

- `agents/` contains contributor references and agent workflows in descriptive Markdown files.
- The root `AGENTS.md` is the repository-wide entry point.
- Do not create a root `README.md` or any `SKILL.md` files.
- Keep one canonical explanation for each technical contract. Agent workflows should link to technical references rather than duplicate them.
- Update the canonical reference when implementation behavior, required options, defaults, or lifecycle assumptions change.
- Verify relative links after moving or renaming guidance.

The [guidance index](README.md) maps the contributor references and agent workflows.

## Change workflow

1. Inspect the implementation, active import graph, relevant guidance, and recent history before editing.
2. Create or reuse a feature branch from the latest `main`; never commit directly to `main`.
3. Make the smallest set of changes that fully addresses the request. Avoid unrelated cleanup.
4. Add no code comments unless explicitly requested.
5. Prefer well-maintained libraries/crates, then well-maintained CLI tools; implement functionality from scratch only when those are unsuitable.
6. Run focused formatting, evaluation, and tests available for changed components. Do not add GitHub Actions unless requested.
7. Review the complete diff and verify internal links; keep topic filenames descriptive rather than creating topic directories with `README.md` files.
8. Open or update a pull request rather than leaving work only on a branch. State validation and known limitations.
9. Do not merge a pull request unless explicitly asked.

When reporting implementation or debugging work, explain the underlying reason as well as the result.
