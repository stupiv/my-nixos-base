{
  bin,
  cacert,
  coreutils,
  fenix,
  lib,
  makeRustPlatform,
  stdenv,
}:
let
  toolchain = fenix.packages.${stdenv.hostPlatform.system}.complete.withComponents [
    "cargo"
    "rustc"
    "rust-std"
    "rustc-codegen-cranelift-preview"
  ];
  rustPlatform = makeRustPlatform {
    cargo = toolchain;
    rustc = toolchain;
  };
in
rustPlatform.buildRustPackage {
  pname = "pancake-to-frappe-crm-v16-${bin}";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.lock
      ./Cargo.toml
      (lib.fileset.fileFilter (file: file.name != "README.md") ./src)
      (lib.fileset.fileFilter (file: file.name != "README.md") ./tests)
    ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  dontCargoUseSystemLibs = true;
  buildFeatures = [ bin ];
  cargoBuildFlags = [ "--bin" bin ];
  checkFeatures = [ bin ];
  cargoTestFlags = [ "--lib" "--test" bin ];
  doCheck = true;
  RUSTFLAGS = "-Zcodegen-backend=cranelift";
  preCheck = ''
    export SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt
    export PATH=${coreutils}/bin:$PATH
  '';
}
