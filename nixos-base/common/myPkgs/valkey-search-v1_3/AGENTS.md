# Valkey Search v1.3 package

This directory contains the active package derivation for Valkey Search 1.3:

- `package.nix` extracts the precompiled `valkeysearch.so` module from the official `valkey/valkey-bundle` container image, runs `autoPatchelfHook` against system libraries (OpenSSL, zlib, c-ares, systemd), and packages it for `x86_64-linux` and `aarch64-linux`.
