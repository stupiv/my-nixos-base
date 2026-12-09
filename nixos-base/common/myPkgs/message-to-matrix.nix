{inputs, ...}: {
  nixpkgs.overlays = [
    (final: prev: {
      myPkgs = prev.myPkgs.overrideScope (myPkgsFinal: myPkgsPrev: {
        message-to-matrix = myPkgsFinal.callPackage ./message-to-matrix/package.nix {
          fenix = inputs.fenix.packages.${final.system};
        };
      });
    })
  ];
}
