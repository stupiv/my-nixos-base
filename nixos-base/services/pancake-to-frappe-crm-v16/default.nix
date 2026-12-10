{
  imports = [
    # ./src
    # ./tests
    # ./Cargo.lock
    # ./Cargo.toml
    # ./default.nix
    ./egress.nix
    ./module.nix
    # ./package.nix
    ./readiness.nix
    # ./README.md
    ./repair.nix
    ./repair-timer.nix
    # ./service-args.nix
    # ./service-hardening.nix
    ./webhook.nix
  ];
}
