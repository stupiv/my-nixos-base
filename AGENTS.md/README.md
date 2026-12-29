# Agent instructions

This directory contains the operating instructions and technical references for coding agents working in this repository. It is an agent-only instruction set.

This repository is a reusable NixOS module library, not a complete host configuration. Keep machine-specific hardware, identity, secrets, and host configuration in the consuming system.

## Before changing code

1. Read the relevant workflow in [Nix module development](nix-module-development.md), [service module development](service-module-development.md), or [Rust service development](rust-service-development.md).
2. Read the relevant technical reference below before changing an exported option, service contract, package, helper, or composition.
3. Inspect the implementation and active import graph; verify assumptions against the current code.

## Agent workflow

- Create or update a feature branch from the latest `main`; never commit directly to `main`.
- Make the smallest set of changes that fully addresses the task. Avoid unrelated edits.
- Add no code comments unless explicitly requested.
- Prefer well-maintained libraries and crates, then maintained CLI tools; implement functionality from scratch only as a last resort.
- Run focused formatting, module evaluation, and tests for changed components. Do not add GitHub Actions unless requested.
- Update the relevant technical reference when implementation behavior or public contracts change.
- Review the complete diff and verify internal links before opening or updating a pull request.
- Open or update a PR rather than leaving work only on a branch. Do not merge it unless explicitly asked.

Keep all repository agent instructions and references in this directory. Use descriptive filenames for topic pages; this README is the single entry point. Do not create root-level `AGENTS.md` or `README.md` files, or `SKILL.md` files.

## Repository and platform references

- [Host integration](host-integration.md): the boundary between reusable modules and consuming hosts.
- [Platform architecture](platform-architecture.md): exported profiles and their shared layer.
- [Shared system](shared-system.md), [laptop profile](laptop-profile.md), and [VPS profile](vps-profile.md): profile-specific contracts.
- [Installation maintenance](installation-maintenance.md) and [installation modules](installation-modules.md): optional host-preparation code and its safety constraints.
- [Package architecture](package-architecture.md) and [package scopes and helpers](package-scopes-and-helpers.md): package ownership, overlays, and shared library functions.

## Service references

- [Service architecture](service-architecture.md): module boundaries and the agent checklist.
- [Service primitives](service-primitives.md): namespaces, proxying, readiness, persistence, and common service building blocks.
- [Application compositions](application-compositions.md): multi-service workload contracts.
- [Sleep-on-idle](sleep-on-idle.md): activation, readiness dependencies, and cgroup lifecycle.
- [Frappe v16 composition](frappe-v16-composition.md) and [Frappe CRM note field](frappe-crm-note-field.md): Frappe deployment and note-field integration.
- [Message-to-Matrix](message-to-matrix.md) and [Pancake-to-Frappe CRM v16](pancake-to-frappe-crm-v16.md): Rust-backed service implementations.

## Agent workflows

- [Repository maintenance](repository-maintenance.md): change workflow and guidance maintenance.
- [Nix module development](nix-module-development.md): NixOS module design, style, and evaluation.
- [Service module development](service-module-development.md): service composition, security, and lifecycle.
- [Rust service development](rust-service-development.md): Rust implementation, testing, and packaging.
