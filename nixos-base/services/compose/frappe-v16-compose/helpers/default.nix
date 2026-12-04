{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  enabled = filterAttrs (name: cfg: cfg.enable) config.myOpt.frappe-v16-compose;

  target-config = pkgs.writeText "my-frappe-helper-targets.json" (builtins.toJSON (
    mapAttrsToList (name: cfg: {
      inherit name;
      benchDir = cfg.frappe.benchDir;
      benchHashPath = cfg.frappe.bench-hash-path;
    }) enabled
  ));

  receiver = pkgs.writeShellScriptBin "my-frappe-helper-receive-bench" (builtins.readFile ./receive-bench.sh);
  copy-bench = pkgs.writeShellApplication {
    name = "my-frappe-helper-copy-bench";
    runtimeInputs = with pkgs; [coreutils jq nix openssh sudo receiver];
    text = builtins.readFile ./copy-bench.sh;
  };
  my-frappe-helper = pkgs.writeShellApplication {
    name = "my-frappe-helper";
    runtimeInputs = [copy-bench];
    text = builtins.readFile ./my-frappe-helper.sh;
  };
in {
  config = mkIf (enabled != {}) {
    environment.systemPackages = [my-frappe-helper pkgs.jq];
    environment.etc."my-frappe-helper/bench-targets.json".source = target-config;
  };
}
