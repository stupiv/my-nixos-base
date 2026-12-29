# Agent guidance

This directory is the single home for contributor references and agent workflows in this repository. Topic pages use descriptive filenames rather than nested `folder/README.md` files.

## Repository and platform

- [Host integration](host-integration.md): the boundary between reusable modules and consuming hosts.
- [Platform architecture](platform-architecture.md): exported profiles and their shared layer.
- [Shared system](shared-system.md), [laptop profile](laptop-profile.md), and [VPS profile](vps-profile.md): profile-specific contracts.
- [Installation maintenance](installation-maintenance.md) and [installation modules](installation-modules.md): optional host-preparation code and its safety constraints.
- [Package architecture](package-architecture.md) and [package scopes and helpers](package-scopes-and-helpers.md): package ownership, overlays, and shared library functions.

## Services

- [Service architecture](service-architecture.md): module boundaries and contribution checklist.
- [Service primitives](service-primitives.md): namespaces, proxying, readiness, persistence, and common service building blocks.
- [Application compositions](application-compositions.md): multi-service workload contracts.
- [Sleep-on-idle](sleep-on-idle.md): activation, readiness dependencies, and cgroup lifecycle.
- [Frappe v16 composition](frappe-v16-composition.md) and [Frappe CRM note field](frappe-crm-note-field.md): Frappe deployment and note-field integration.
- [Message-to-Matrix](message-to-matrix.md) and [Pancake-to-Frappe CRM v16](pancake-to-frappe-crm-v16.md): Rust-backed service implementations.
- [Retired modules](retired-modules.md): inactive modules that require review before reuse.

## Agent workflows

- [Repository maintenance](repository-maintenance.md): change workflow, documentation maintenance, and pull requests.
- [Nix module development](nix-module-development.md): NixOS module design, style, and evaluation.
- [Service module development](service-module-development.md): service composition, security, and lifecycle.
- [Rust service development](rust-service-development.md): Rust implementation, testing, and packaging.

Start with the root [AGENTS.md](../AGENTS.md), then follow the workflow and technical reference relevant to the change. Keep each technical contract in one canonical file and update its links when filenames change.
