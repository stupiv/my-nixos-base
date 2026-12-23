{
  config,
  lib,
  ...
}:
with lib; let
  inherit (config.myOpt.users-and-groups) groups users;
in {
  options.myOpt.users-and-groups = {
    groups = mkOption {
      default = {};
      type = types.attrsOf (types.submodule {
        options.modules = mkOption {
          default = {};
          type = types.attrsOf types.anything;
        };
      });
    };
    users = mkOption {
      default = {};
      type = types.attrsOf (types.submodule {
        options = {
          groups = mkOption {
            default = [];
            type = types.listOf types.str;
          };
          modules = mkOption {
            default = {};
            type = types.attrsOf types.anything;
          };
          ids = mkOption {
            default = {};
            type = types.attrsOf types.anything;
          };
        };
      });
    };
  };

  config = {
    assertions = flatten (mapAttrsToList (username: user:
      map (group: {
        assertion = hasAttr group groups;
        message = "myOpt.users-and-groups.users.${username} references unknown group '${group}'.";
      }) user.groups
    ) users);

    myOpt = mkMerge (mapAttrsToList (username: user:
      mkMerge (
        map (group:
          if hasAttr group groups
          then mapAttrs (module: settings: {
            ${module}.${username} = settings;
          }) groups.${group}.modules
          else {}
        ) user.groups
        ++ [
          (mapAttrs (module: settings: {
            ${module}.${username} = settings;
          }) user.modules)
          (mapAttrs (module: id: {
            ${module}.${username} = {
              uid = mkForce id;
              gid = mkForce id;
            };
          }) user.ids)
        ]
      )
    ) users);
  };
}
