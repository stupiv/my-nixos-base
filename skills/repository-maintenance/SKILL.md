---
name: repository-maintenance
description: Use when making changes, updating documentation, or opening pull requests in stupiv/my-nixos-base.
---

# Repository maintenance

## Documentation boundaries

- Put human-facing explanations, setup guidance, configuration examples, and operational references in `docs/`.
- Put reusable agent procedures in `skills/`, with one `SKILL.md` per skill.
- Do not create or retain `AGENTS.md` files.
- Keep the root `README.md` as the human entry point. Update it when navigation or repository-level behavior changes.
- Keep a `README.md` in each documentation directory. Update the relevant page when code behavior, required options, defaults, or operational assumptions change.
- Keep relative documentation links valid after moving or renaming pages.

## Change workflow

1. Inspect the current implementation, relevant documentation, and recent history before editing.
2. Create or reuse a feature branch from the latest `main`; never commit directly to `main`.
3. Make the smallest set of changes that fully addresses the request. Avoid unrelated cleanup.
4. Add no code comments unless explicitly requested.
5. Prefer well-maintained libraries/crates, then well-maintained CLI tools; implement functionality from scratch only when those are unsuitable.
6. Run focused formatting, evaluation, and tests available for the changed components. Do not add GitHub Actions unless requested.
7. Review the complete diff, check documentation links, and verify that no `AGENTS.md` files remain.
8. Before reporting a pull request, ensure it is mergeable, update the root `README.md` and any relevant documentation pages, and create any missing documentation README files.
9. Open or update a pull request rather than leaving the work only on a branch. Keep the PR focused and describe validation and known limitations.

Do not merge a pull request unless explicitly asked. Explain the reason for design choices when reporting implementation or debugging work; the underlying cause matters, not just the final change.
