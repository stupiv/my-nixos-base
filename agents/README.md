# Agent instructions

This directory contains the operating instructions and technical references for coding agents working in this repository. It is an agent-only instruction set.

These files are self-maintained by coding agents. Agents are responsible for keeping the relevant workflows and technical references accurate as part of implementation work; human contributors are not expected to maintain this directory. Keep one canonical explanation for each technical contract and update it when implementation behavior, public contracts, defaults, or lifecycle assumptions change. Treat `agents/` as an evolving knowledge base: improve its organization, accuracy, discoverability, and information density when doing so can reduce context loading, repeated investigation, unnecessary tool calls, or reasoning effort in future sessions. Preserve essential context; do not optimize for brevity at the expense of correctness or completeness.

This repository is a reusable NixOS module library, not a complete host configuration. Keep machine-specific hardware, identity, secrets, and host configuration in the consuming system.

## Start here

Use the task map to load the general workflow that applies to the change. If a task crosses domains, read each applicable workflow.

| Task | Read first | Implementation entry points |
| --- | --- | --- |
| Change exported profiles or host contracts | [Nix module development](nix-module-development.md), [Validation](validation.md) | `flake.nix`, `laptop-base/default.nix`, `vps-base/default.nix` |
| Change shared system policy, Nix options, assertions, helpers, or packages | [Nix module development](nix-module-development.md), [Validation](validation.md) | `nixos-base/default.nix`, `nixos-base/common/`, and the relevant module |
| Change a service module, shared primitive, or application composition | [Service module development](service-module-development.md), [Validation](validation.md) | `nixos-base/services/default.nix`, `nixos-base/services/compose/default.nix`, and the relevant service |
| Change Hermes Agent configuration, options, or bundled skills | [Hermes Agent](hermes-agent.md), [Service module development](service-module-development.md), [Validation](validation.md) | `nixos-base/services/hermes-agent.nix`, `nixos-base/services/hermes-agent/` |
| Change Rust service behavior or packaging | [Rust service development](rust-service-development.md), [Validation](validation.md) | `nixos-base/services/message-to-matrix/` or `nixos-base/services/pancake-to-frappe-crm-v16/` |
| Change optional host-preparation modules | [Nix module development](nix-module-development.md), [Validation](validation.md) | `install/` |
| Change repository guidance or its validation | [Repository maintenance](repository-maintenance.md), [Validation](validation.md) | `agents/`, `scripts/check-agent-doc-links.py` |

For component-specific contracts, open the topic reference whose filename matches the implementation being changed. These specific references link back to the applicable general workflows. The listed paths are navigation aids, not substitutes for inspecting the current active import graph and option definitions.

## Before changing code

1. Read the workflow named in the task map.
2. Read the canonical technical reference for the option, service contract, package, helper, or composition being changed.
3. Inspect the implementation, active import graph, and recent history; verify assumptions against current code.
4. Identify the relevant validation in [Validation](validation.md) before editing.

## Agent workflow

- Create or update a feature branch from the latest `main`; never commit directly to `main`.
- Make the smallest set of changes that fully addresses the task. Avoid unrelated edits.
- Add no code comments unless explicitly requested.
- Prefer well-maintained libraries and crates, then maintained CLI tools; implement functionality from scratch only as a last resort.
- Run focused formatting, module evaluation, and tests for changed components. Do not add GitHub Actions unless requested.
- Update the relevant technical reference when implementation behavior or public contracts change.
- Review the complete diff and verify internal links before opening or updating a pull request.
- Open or update a PR rather than leaving work only on a branch. State validation performed and known limitations in the PR. Do not merge it unless explicitly asked.

Keep detailed agent workflows and references in this directory. Use descriptive filenames for topic pages; this README is the single entry point. Do not create `SKILL.md` files.
