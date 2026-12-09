{ curl, fenix, jq, makeRustPlatform, stdenv }:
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
  pname = "pancake-to-frappe-crm-v16";
  version = "0.1.0";
  src = ./.;
  cargoLock.lockFile = ./Cargo.lock;
  nativeBuildInputs = [ curl jq ];
  doCheck = true;
  RUSTFLAGS = "-Zcodegen-backend=cranelift";
}
