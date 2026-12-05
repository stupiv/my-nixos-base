{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
with lib; let
in {
  nix.settings.trusted-users = [
    config.myOpt.admin.username
  ]; # You must add trusted-public-keys before deleting this
}
