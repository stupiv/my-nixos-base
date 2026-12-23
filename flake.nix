{
  inputs = {
    nixpkgs.follows = "nixpkgs-2611";
    nixpkgs-2611.url = "github:nixos/nixpkgs/1fbe61b5b2777efca71359c92e61e1a638760997"; # See https://channels.nixos.org/nixos-26.11/git-revision
    # nixpkgs-2705.url = "github:nixos/nixpkgs/..."; # See https://channels.nixos.org/nixos-unstable/git-revision
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hermes-agent = {
      url = "github:NousResearch/hermes-agent/v1.0.8"; # See https://github.com/NousResearch/hermes-agent/tags
      # No inputs.nixpkgs.follows for hermes-agent.cachix.org to work
    };

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko/?ref=latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-flatpak.url = "github:gmodena/nix-flatpak/?ref=latest";
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    oisd = {
      url = "github:sjhgvr/oisd";
      flake = false;
    };
    fenix = {
      url = "github:nix-community/fenix/monthly";
      # No inputs.nixpkgs.follows for fenix.cachix.org to work
    };
  };
  outputs = inputs: (inputs.flake-parts.lib.mkFlake {inherit inputs;} {
    systems = ["x86_64-linux" "aarch64-linux"];
    flake.nixosModules.laptop-base = ./laptop-base;
    flake.nixosModules.vps-base = ./vps-base;
  });
}
