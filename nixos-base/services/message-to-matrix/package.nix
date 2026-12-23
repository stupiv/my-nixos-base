{
  lib,
  makeRustPlatform,
  fenix,
  aws-lc,
  pkg-config,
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

    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [
        ./Cargo.lock
        ./Cargo.toml
        (lib.fileset.fileFilter (file: file.name != "README.md") ./src)
      ];
    };
    cargoLock.lockFile = ./Cargo.lock;

    buildInputs = [aws-lc];
    nativeBuildInputs = [pkg-config];

    buildType = "debug";
    doCheck = true;

    meta = {
      description = "TOTP-gated Unix-socket service that sends messages to a Matrix room";
      license = lib.licenses.mit;
      platforms = ["x86_64-linux" "aarch64-linux"];
      mainProgram = "message-to-matrix";
    };
  }
