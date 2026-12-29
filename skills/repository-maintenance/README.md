---
name: repository-maintenance
description: Use when making changes, updating documentation, or opening pull requests in stupiv/my-nixos-base.
---

# Repository maintenance

## Documentation boundaries

- `docs/` is contributor-only: keep architecture, module interfaces, implementation constraints, and validation guidance there.
- `skills/` contains reusable agent workflows; each skill lives in `skills/<name>/README.md`.
- Do not create `SKILL.md` files.
- Keep no root `README.md`; repository-wide agent instructions belong in the root `AGENTS.md`.
- Use `folder-name/README.md` for every detailed documentation topic and skill. Keep a `README.md` index in each category directory.
- Keep one canonical explanation for each technical contract. Skills link to docs instead of copying implementation reference details.
- Update the canonical contributor reference when implementation behavior, required options, defaults, or lifecycle assumptions change.
- Verify relative links after moving or renaming documentation.

The documentation map is in [`docs/README.md`](../../docs/README.md). Read the root [`AGENTS.md`](../../AGENTS.md) for repository-wide instructions.

## Change workflow

1. Inspect the implementation, active import graph, relevant documentation, and recent history before editing.
2. Create or reuse a feature branch from the latest `main`; never commit directly to `main`.
3. Make the smallest set of changes that fully addresses the request. Avoid unrelated cleanup.
4. Add no code comments unless explicitly requested.
5. Prefer well-maintained libraries/crates, then well-maintained CLI tools; implement functionality from scratch only when those are unsuitable.
6. Run focused formatting, evaluation, and tests available for changed components. Do not add GitHub Actions unless requested.
7. Review the complete diff, validate documentation links and directory indexes, and confirm that no root `README.md` or `SKILL.md` files were introduced.
8. Open or update a pull request rather than leaving work only on a branch. State validation and known limitations.
9. Do not merge a pull request unless explicitly asked.

When reporting implementation or debugging work, explain the underlying reason as well as the result.
