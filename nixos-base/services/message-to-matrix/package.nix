{
  lib,
  makeRustPlatform,
  fenix,
}: let
  toolchain = fenix.complete.withComponents [
    "cargo"
    "rustc"
    "rust-std"
    "rustc-codegen-cranelift-preview"
  ];
  craneliftRustPlatform = makeRustPlatform {
    cargo = toolchain;
    rustc = toolchain;
  };
in
  craneliftRustPlatform.buildRustPackage {
    pname = "message-to-matrix";
    version = "0.1.0";

    src = ./.;
    cargoLock.lockFile = ./Cargo.lock;

    buildType = "debug";
    doCheck = true;

    meta = {
      description = "Unix-socket TOTP-gated daemon that sends a message to a fixed Matrix room";
      license = lib.licenses.mit;
      platforms = ["x86_64-linux" "aarch64-linux"];
      mainProgram = "message-to-matrix";
    };
  }
