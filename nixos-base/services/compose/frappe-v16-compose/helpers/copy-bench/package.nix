{
  lib,
  writeShellApplication,
  coreutils,
  gawk,
  nix,
  openssh,
  rsync,
}:
writeShellApplication {
  name = "my-frappe-helper-copy-bench";
  runtimeInputs = [coreutils gawk nix openssh rsync];
  text =
    ''
      preflight_tmp_script=${lib.escapeShellArg ./preflight-tmp.sh}
      preflight_target_script=${lib.escapeShellArg ./preflight-target.sh}
      transfer_session_script=${lib.escapeShellArg ./transfer-session.sh}
      receive_bench_script=${lib.escapeShellArg ./receive-bench.sh}
    ''
    + builtins.readFile ./copy-bench.sh;
}
