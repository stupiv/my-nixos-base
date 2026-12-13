{
  app,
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
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ./Cargo.lock
      (app + "/Cargo.toml")
      (app + "/src/lib.rs")
      (app + "/src/main.rs")
      (app + "/tests/${bin}.rs")
      ../src/lib.rs
      ../tests/common/mod.rs
    ];
  };
in
rustPlatform.buildRustPackage {
  pname = "pancake-to-frappe-crm-v16-${bin}";
  version = "0.1.0";
  inherit src;
  cargoRoot = bin;
  buildAndTestSubdir = bin;
  cargoLock.lockFile = src + "/package/Cargo.lock";
  postPatch = ''
    ln -s ${src}/package/Cargo.lock ${bin}/Cargo.lock
  '';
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
