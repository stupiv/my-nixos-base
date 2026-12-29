# Documentation

This directory contains human-facing reference material. Agent procedures live in [`skills/`](../skills/README.md); skills link here for authoritative configuration and operational details.

## Host integration

- [Host flake integration](host/README.md): exported modules, required inputs, host options, and a complete configuration example.

## Platform profiles

- [Platform overview](platform/README.md)
- [Shared NixOS layer](platform/shared-system.md): shared system policy, required values, DNSCrypt, terminal tools, and inactive shared modules.
- [Laptop profile](platform/laptop.md): desktop options, hardware behavior, Home Manager, package-set requirements, and parked laptop modules.
- [VPS profile](platform/vps.md): server integration and host responsibilities.

## Installation and packages

- [Installation workflow](operations/README.md): optional installation modules, hardware detection, disk layout, and SOPS provisioning.
- [Package and helper reference](packages/README.md): `myPkgs`, `pkgs.myLib`, custom packages, and their contracts.

## Services

- [Service architecture](services/README.md): service inventory and links to focused references.
- [Service primitives](services/primitives.md): namespaces, Squid, socket proxies, PostgreSQL, Open WebUI, and composition conventions.
- [Sleep-on-idle](services/sleep-on-idle.md): socket activation, readiness, cgroup membership, and freezing.
- [Application compositions](services/compositions.md): active compositions and parked examples.
- [Frappe v16](services/frappe-v16.md)
- [Message-to-Matrix](services/message-to-matrix.md)
- [Pancake-to-Frappe CRM v16](services/pancake-to-frappe-crm-v16.md)
- [Frappe CRM note fields](services/frappe-crm-note-field.md)
- [Retired service modules](services/retired.md)

Start with [host flake integration](host/README.md) when consuming these modules from another NixOS configuration.
