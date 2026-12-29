# Repository agent instructions

This repository is a reusable NixOS module library, not a complete host configuration. Keep machine-specific hardware, identity, secrets, and host configuration in consuming systems.

## Agent guidance

Detailed workflows and technical references live in [agents/](agents/README.md). Start with [agents/README.md](agents/README.md), select the workflow for the task, and read the relevant component references. Read multiple workflows when a task crosses domains.

Files under `agents/` are maintained by coding agents. Keep them accurate as part of implementation work: update the affected canonical references when behavior, public contracts, defaults, or lifecycle assumptions change. Do not rely on human contributors to maintain these files or defer required updates to separate work. Avoid duplicating technical explanations.

## Workflow

1. Inspect the current implementation, active import graph, relevant agent guidance, and recent history before editing.
2. Create or reuse a feature branch from the latest `main`; never commit directly to `main`.
3. Make the smallest set of changes that fully addresses the task. Avoid unrelated cleanup.
4. Add no code comments unless explicitly requested.
5. Prefer well-maintained libraries and crates, then maintained CLI tools; implement functionality from scratch only when those are unsuitable.
6. Run focused formatting, evaluation, and tests appropriate to the changed components. Do not add GitHub Actions unless requested.
7. Update the relevant reference under `agents/` when implementation behavior or public contracts change.
8. Review the complete diff and verify internal links before opening or updating a pull request.
9. Open or update a PR rather than leaving work only on a branch. State validation and known limitations. Do not merge unless explicitly asked.

For task-specific workflows, implementation maps, and validation commands, follow the [agent guidance index](agents/README.md).
