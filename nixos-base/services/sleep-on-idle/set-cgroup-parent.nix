{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.sleep-on-idle;

  member-services = cfg: unique (
    cfg.set-cgroup-parent.systemd-services
    ++ map (oci-con: outerCfg.virtualisation.oci-containers.containers.${oci-con}.serviceName) cfg.set-cgroup-parent.oci-containers
    ++ map (nixos-con: "container@${nixos-con}") cfg.set-cgroup-parent.nixos-containers
  );
  member-units = cfg: map (unit:
    if hasSuffix ".service" unit
    then unit
    else "${unit}.service"
  ) (member-services cfg);
in {
  config = mkIf (instances != {}) {
    systemd.targets = mkMerge (mapAttrsToList (name: cfg: let
      units = member-units cfg;
    in {
      ${cfg.sliceName} = {
        description = "Restart target for sleep-on-idle workload ${name}";
        wants = [cfg.freezeUnit] ++ units;
        after = [cfg.freezeUnit] ++ units;
      };
    }) instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg:
      genAttrs (member-services cfg) (_: {
        partOf = ["${cfg.sliceName}.target"];
        wantedBy = mkForce ["${cfg.freezeUnit}"];
        after = [cfg.freezeUnit];
        unitConfig = {
          # StopWhenUnneeded = false;
        };
        serviceConfig = {
          Slice = mkForce "${cfg.sliceUnit}";
          # RemainAfterExit = true;
        };
      })
    ) instances);

    virtualisation.oci-containers.containers = mkMerge (mapAttrsToList (name: cfg: (genAttrs cfg.set-cgroup-parent.oci-containers (_: {
        extraOptions = ["--cgroup-parent=${cfg.sliceUnit}"];
      })))
      instances);
  };
}
