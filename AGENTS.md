# Contributor instructions

This repository is a reusable NixOS module library. It does not contain a complete host configuration, and the root directory intentionally has no README.

## Read before changing code

1. Read the relevant skill in skills/<skill-name>/README.md.
2. Read the relevant contributor reference under docs/ before changing an exported option, service contract, package, helper, or composition.
3. Inspect the implementation and its active import graph; do not assume parked or unmaintained modules are maintained or imported.

## Documentation

- docs/ is for repository contributors. Keep architecture, module interfaces, implementation constraints, and validation guidance there.
- Use folder-name/README.md for every documentation topic; do not add flat *.md topic pages.
- Keep a README.md index in each documentation directory.
- skills/ contains agent workflows. Each skill is the README.md in its own directory; do not create SKILL.md files.
- Skills should link to canonical documentation rather than duplicate technical reference material.
- Do not create a root README.md.

## Change workflow

- Create or update a feature branch from the latest main; never commit directly to main.
- Make the smallest set of changes that fully addresses the request. Avoid unrelated edits.
- Add no code comments unless explicitly requested.
- Prefer well-maintained libraries/crates, then maintained CLI tools; implement functionality from scratch only when those are unsuitable.
- Run focused formatting, module evaluation, and tests for the changed components. Do not add GitHub Actions unless requested.
- Update contributor documentation when implementation behavior or public contracts change.
- Review the complete diff, documentation links, and directory indexes before opening or updating a pull request.
- Open or update a PR rather than leaving work only on a branch. Do not merge it unless explicitly asked.

For Nix and service-specific conventions, follow the relevant skill and the canonical references linked from it.
