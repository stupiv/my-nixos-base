{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  enabled = filterAttrs (name: cfg: cfg.enable) config.myOpt.frappe-v16-compose;

  target-config = pkgs.writeText "my-frappe-helper-targets.conf" (
    concatStringsSep "\n" (
      mapAttrsToList (name: cfg: "${name}\t${cfg.frappe.benchDir}\t${cfg.frappe.bench-hash-path}") enabled
    ) + "\n"
  );

  copy-bench = pkgs.callPackage ./copy-bench/package.nix {};

  my-frappe-helper = pkgs.writeShellApplication {
    name = "my-frappe-helper";
    text =
      ''
        COPY_BENCH=${escapeShellArg (getExe copy-bench)}
      ''
      + builtins.readFile ./my-frappe-helper.sh;
  };
in {
  config = mkIf (enabled != {}) {
    environment.systemPackages = [my-frappe-helper];
    environment.etc."my-frappe-helper/bench-targets.conf".source = target-config;
  };
}
