{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib; let
  mkFlatpakPath = desktop: "${config.xdg.dataHome}/flatpak/exports/share/applications/${desktop}";
in {
  services.syncthing.enable = mkDefault true;

  services.flatpak.packages = [
  ];
  xdg.mimeApps.defaultApplicationPackages = with pkgs; [
    qview
    mpv
    zed-editor
  ];
  home.packages =
    config.xdg.mimeApps.defaultApplicationPackages
    ++ (with pkgs; [
      onlyoffice-desktopeditors
      pinta
      flameshot
      resources
      kdePackages.krecorder
    ]);
  xdg.autostart.entries = [
  ];
}
