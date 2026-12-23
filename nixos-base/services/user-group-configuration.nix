{
  config,
  lib,
  ...
}:
with lib; let
  inherit (config.myOpt.user-group-configuration) groups users;
in {
  options.myOpt.user-group-configuration = {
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
            type = types.attrsOf types.str;
          };
        };
      });
    };
  };

  config = mkIf (users != {}) (mkMerge (
    [
      {
        assertions = flatten (mapAttrsToList (username: user:
          map (group: {
            assertion = hasAttr group groups;
            message = "myOpt.user-group-configuration.users.${username} references unknown group '${group}'.";
          }) user.groups
          ++ map (module: {
            assertion = hasAttr module user.ids;
            message = "myOpt.user-group-configuration.users.${username} configures module '${module}' without an instance ID.";
          }) (unique (
            concatMap (group:
              if hasAttr group groups
              then attrNames groups.${group}.modules
              else []
            ) user.groups
            ++ attrNames user.modules
          ))
        ) users);
      }
    ]
    ++ concatLists (mapAttrsToList (_: user:
      concatMap (group:
        if hasAttr group groups
        then mapAttrsToList (module: configuration:
          if hasAttr module user.ids then {
            myOpt.${module}.${user.ids.${module}} = configuration;
          } else {}
        ) groups.${group}.modules
        else []
      ) user.groups
    ) users)
    ++ concatLists (mapAttrsToList (_: user:
      mapAttrsToList (module: configuration:
        if hasAttr module user.ids then {
          myOpt.${module}.${user.ids.${module}} = configuration;
        } else {}
      ) user.modules
    ) users)
    ++ concatLists (mapAttrsToList (_: user:
      mapAttrsToList (module: id: {
        myOpt.${module}.${id} = {};
      }) user.ids
    ) users)
  ));
}
