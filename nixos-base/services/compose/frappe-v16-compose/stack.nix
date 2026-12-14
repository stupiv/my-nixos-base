{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (instances != {}) {
    systemd.targets = mkMerge (mapAttrsToList (name: cfg: let
      units =
        map (containerName: "${outerCfg.virtualisation.oci-containers.containers.${containerName}.serviceName}.service") cfg.oci-containers
        ++ ["container@${cfg.nixos-container.name}.service"];
    in {
      ${name} = {
        description = "Frappe Compose stack ${name}";
        wants = units;
        after = units;
      };
    }) instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg:
      genAttrs (
        map (containerName: outerCfg.virtualisation.oci-containers.containers.${containerName}.serviceName) cfg.oci-containers
        ++ ["container@${cfg.nixos-container.name}"]
      ) (_: {
        partOf = ["${name}.target"];
      })
    ) instances);
  };
}
