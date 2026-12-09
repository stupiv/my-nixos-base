{
  lib,
  writeShellApplication,
  coreutils,
  nix,
  openssh,
  rsync,
  util-linux,
}:
writeShellApplication {
  name = "my-frappe-helper-copy-bench";
  runtimeInputs = [coreutils nix openssh rsync util-linux];
  text =
    ''
      preflight_instance_script=${lib.escapeShellArg ./preflight-instance.sh}
      preflight_target_script=${lib.escapeShellArg ./preflight-target.sh}
      transfer_session_script=${lib.escapeShellArg ./transfer-session.sh}
      receive_bench_script=${lib.escapeShellArg ./receive-bench.sh}
    ''
    + builtins.readFile ./copy-bench.sh;
}
