{ lib, ... }:
{
  nixpkgs.overlays = lib.mkBefore [
    (final: prev: {
      myPkgs = prev.lib.makeScope prev.newScope (self: {
        valkey-search-v1_3 = self.callPackage ./valkey-search-v1_3.nix {};
      });
    })
  ];
}
