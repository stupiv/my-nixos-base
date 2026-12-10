{
  nixpkgs.overlays = [
    (final: prev: {
      myLib = prev.myLib.overrideScope (_: _: {
        hostFromUrl = url:
          let
            match = builtins.match "^https://([A-Za-z0-9.-]+)(/.*)?$" url;
          in
            if match == null
            then null
            else builtins.elemAt match 0;
      });
    })
  ];
}
