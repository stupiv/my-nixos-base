{
  nixpkgs.overlays = [
    (final: prev: {
      myPkgs = prev.myPkgs.overrideScope (myPkgsFinal: myPkgsPrev: {
        valkey-search-v1_3 = myPkgsFinal.callPackage ./valkey-search-v1_3/package.nix {};
      });
    })
  ];
}
