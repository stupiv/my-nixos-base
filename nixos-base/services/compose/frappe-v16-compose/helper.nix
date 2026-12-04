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

  my-frappe-helper = pkgs.writeShellApplication {
    name = "my-frappe-helper";
    runtimeInputs = with pkgs; [coreutils jq nix openssh sudo];
    text = builtins.readFile ./my-frappe-helper.sh;
  };
in {
  config = mkIf (enabled != {}) {
    environment.systemPackages = [my-frappe-helper];
    environment.etc."my-frappe-helper/bench-targets.json".source = target-config;
  };
}
