---
name: repository-maintenance
description: Use when making repository changes, maintaining agent guidance, or opening pull requests in stupiv/my-nixos-base.
---

# Repository maintenance

## Agent guidance

- `AGENTS.md/` contains the repository instructions, technical references, and workflows for agents.
- `AGENTS.md/README.md` is the single entry point and task router.
- Use descriptive filenames for topic references and workflows.
- Keep one canonical explanation for each technical contract. Workflows should link to technical references rather than duplicate them.
- Keep implementation paths in technical references so agents can verify documented behavior against source.
- Update the relevant reference when implementation behavior, required options, defaults, or lifecycle assumptions change.
- Verify relative links after moving or renaming guidance; run the check in [Validation](validation.md).
- Do not create root-level `AGENTS.md` or `README.md` files, or `SKILL.md` files.

## Change workflow

1. Inspect the implementation, active import graph, relevant agent guidance, and recent history before editing.
2. Create or reuse a feature branch from the latest `main`; never commit directly to `main`.
3. Make the smallest set of changes that fully addresses the request. Avoid unrelated cleanup.
4. Add no code comments unless explicitly requested.
5. Prefer well-maintained libraries/crates, then well-maintained CLI tools; implement functionality from scratch only when those are unsuitable.
6. Run focused formatting, evaluation, and tests available for changed components. Do not add GitHub Actions unless requested.
7. Review the complete diff, check for stale or duplicate guidance, and verify internal links.
8. Open or update a pull request rather than leaving work only on a branch. State validation and known limitations.
9. Do not merge a pull request unless explicitly asked.

When reporting implementation or debugging work, explain the underlying reason as well as the result.
