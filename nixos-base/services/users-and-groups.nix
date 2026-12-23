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

    myOpt = foldl' recursiveUpdate {} (mapAttrsToList (username: user:
      listToAttrs (map (module:
        nameValuePair module {
          ${username} =
            recursiveUpdate
              (foldl' recursiveUpdate {} (map (group:
                if hasAttr group groups
                then groups.${group}.modules.${module} or {}
                else {}
              ) user.groups))
              (user.modules.${module} or {})
            // optionalAttrs (hasAttr module user.ids) {
              uid = user.ids.${module};
              gid = user.ids.${module};
            };
        }
      ) (unique (
        concatMap (group:
          if hasAttr group groups
          then attrNames groups.${group}.modules
          else []
        ) user.groups
        ++ attrNames user.modules
        ++ attrNames user.ids
      )))
    ) users);
  };
}
