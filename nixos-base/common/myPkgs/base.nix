{lib, ...}: {
  nixpkgs.overlays = lib.mkBefore [
    (final: prev: {
      myPkgs = prev.lib.makeScope prev.newScope (self: {});
    })
  ];
}
