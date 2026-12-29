# Contributor instructions

This repository is a reusable NixOS module library. It does not contain a complete host configuration, and the root directory intentionally has no README.

## Read before changing code

1. Read the relevant workflow in [Nix module development](agents/nix-module-development.md), [service module development](agents/service-module-development.md), or [Rust service development](agents/rust-service-development.md).
2. Read the relevant technical reference in [the agent guidance index](agents/README.md) before changing an exported option, service contract, package, helper, or composition.
3. Inspect the implementation and its active import graph; do not assume parked or unmaintained modules are maintained or imported.

## Guidance structure

- [agents/](agents/README.md) contains contributor references and agent workflows.
- Use descriptive filenames for individual topics; keep technical contracts in their canonical reference and link workflows to them.
- Keep this root file as the repository-wide entry point; do not create a root README.md or SKILL.md.

## Change workflow

- Create or update a feature branch from the latest main; never commit directly to main.
- Make the smallest set of changes that fully addresses the request. Avoid unrelated edits.
- Add no code comments unless explicitly requested.
- Prefer well-maintained libraries/crates, then maintained CLI tools; implement functionality from scratch only as a last resort.
- Run focused formatting, module evaluation, and tests for the changed components. Do not add GitHub Actions unless requested.
- Update contributor references when implementation behavior or public contracts change.
- Review the complete diff and verify all internal links before opening or updating a pull request.
- Open or update a PR rather than leaving work only on a branch. Do not merge it unless explicitly asked.

For Nix and service-specific conventions, follow the relevant workflow and technical references under agents/.
