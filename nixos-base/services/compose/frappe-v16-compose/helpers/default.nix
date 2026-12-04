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

  command = name: pkgs.writeShellApplication {
    name = "my-frappe-helper-${name}";
    runtimeInputs = with pkgs; [coreutils jq nix openssh sudo];
    text = builtins.readFile (./. + "/${name}.sh");
  };
  copy-bench = command "copy-bench";
  receive-bench = command "receive-bench";
  my-frappe-helper = pkgs.writeShellApplication {
    name = "my-frappe-helper";
    text = ''
      case "''${1:-}" in
        copy-bench) shift; exec ${copy-bench}/bin/my-frappe-helper-copy-bench "$@" ;;
        receive-bench) shift; exec ${receive-bench}/bin/my-frappe-helper-receive-bench "$@" ;;
        *) echo "Usage: my-frappe-helper {copy-bench|receive-bench} [options]" >&2; exit 2 ;;
      esac
    '';
  };
in {
  config = mkIf (enabled != {}) {
    environment.systemPackages = [my-frappe-helper];
    environment.etc."my-frappe-helper/bench-targets.json".source = target-config;
  };
}
