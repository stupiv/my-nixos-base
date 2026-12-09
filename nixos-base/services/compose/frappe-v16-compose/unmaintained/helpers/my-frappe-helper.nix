{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  instances = filterAttrs (name: cfg: cfg.enable) config.myOpt.frappe-v16-compose;

  target-config = pkgs.writeText "my-frappe-helper-targets.conf" (
    concatStringsSep "\n" (
      mapAttrsToList (name: cfg: "${name}\t${cfg.frappe.benchDir}\t${cfg.frappe.bench-hash-path}") instances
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
  config = mkIf (instances != {}) {
    environment.systemPackages = [my-frappe-helper];
    environment.etc."my-frappe-helper/bench-targets.conf".source = target-config;
  };
}
