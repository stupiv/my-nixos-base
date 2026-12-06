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

  preflight-tmp = pkgs.writeShellScriptBin "my-frappe-helper-preflight-tmp" (builtins.readFile ./preflight-tmp.sh);
  preflight-target = pkgs.writeShellScriptBin "my-frappe-helper-preflight-target" (builtins.readFile ./preflight-target.sh);
  transfer-session = pkgs.writeShellScriptBin "my-frappe-helper-transfer-session" (builtins.readFile ./transfer-session.sh);
  receiver = pkgs.writeShellScriptBin "my-frappe-helper-receive-bench" (builtins.readFile ./receive-bench.sh);
  copy-bench = pkgs.writeShellApplication {
    name = "my-frappe-helper-copy-bench";
    runtimeInputs = with pkgs; [coreutils nix openssh rsync preflight-tmp preflight-target transfer-session receiver];
    text = builtins.readFile ./copy-bench.sh;
  };
  my-frappe-helper = pkgs.writeShellApplication {
    name = "my-frappe-helper";
    runtimeInputs = [copy-bench];
    text = builtins.readFile ./my-frappe-helper.sh;
  };
in {
  config = mkIf (enabled != {}) {
    environment.systemPackages = [my-frappe-helper];
    environment.etc."my-frappe-helper/bench-targets.conf".source = target-config;
  };
}
