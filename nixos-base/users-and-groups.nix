{
  config,
  lib,
  ...
}:
with lib; let
  cfg = config.myOpt.users-and-groups;
  inherit (cfg) groups users;

  modulesForUser = user:
    unique (
      concatMap (
        group:
          if hasAttr group groups
          then attrNames groups.${group}.modules
          else []
      ) user.groups
      ++ attrNames user.modules
      ++ attrNames user.ids
    );

  moduleConfig = module: user:
    let
      groupModules = map (
        group:
          if hasAttr group groups
          then groups.${group}.modules.${module} or {}
          else {}
      ) user.groups;
      inherited = foldl' recursiveUpdate {} groupModules;
      merged = recursiveUpdate inherited (user.modules.${module} or {});
    in
      merged
      // optionalAttrs (hasAttr module user.ids) {
        uid = user.ids.${module};
        gid = user.ids.${module};
      };

  userConfig = username: user:
    listToAttrs (map (
      module:
        nameValuePair module {
          ${username} = moduleConfig module user;
        }
    ) (modulesForUser user));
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

    myOpt = foldl' recursiveUpdate {} (mapAttrsToList userConfig users);
  };
}
