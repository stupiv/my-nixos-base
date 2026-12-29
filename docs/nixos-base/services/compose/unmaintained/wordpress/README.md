# Parked WordPress composition

This directory preserves an inactive WordPress composition. It runs WordPress in a NixOS container and connects PHP-FPM through a Unix socket; plugin and theme files can be fetched as hash-pinned derivations.

The directory has no `default.nix`, and its parent is excluded from the active compose imports. Its files include:

- `wordpress-compose.nix`, which declares the container, site, and proxy configuration.
- `wpFetch.nix`, which defines fetch helpers for WordPress plugins and themes.
- `wp-plugins.nix`, which adds a set of plugin packages through a package-scope overlay.

Treat the implementation as a reference, not a maintained deployment recipe. Before reviving it, reconcile the two fetcher interfaces, verify the PHP-FPM socket and health-check behavior, provide persistent storage and database settings, and port its proxy and activation wiring to the active service modules. Importing the parent `unmaintained` directory alone does not activate this subtree.

See the [parked compositions overview](../README.md) and the [sleep-on-idle guide](../../../sleep-on-idle/README.md).