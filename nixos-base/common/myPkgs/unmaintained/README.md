# Parked package builds

This directory contains unmaintained or inactive package expressions.

- `valkey-search-v1_3.nix` provides an experimental from-source build recipe for Valkey Search using CMake, static protobuf, static gtest, and static abseil. The active package instead extracts the precompiled shared library from the upstream `valkey/valkey-bundle` container image.
