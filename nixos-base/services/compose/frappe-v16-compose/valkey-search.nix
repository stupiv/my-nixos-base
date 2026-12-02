{
  lib,
  stdenv,
  cmake,
  ninja,
  pkg-config,
  abseil-cpp,
  grpc,
  protobuf,
  re2,
  gtest,
}:
let
  # Pin both source trees to immutable Git commits. Valkey Search does not
  # publish a binary release asset.
  src = builtins.fetchGit {
    url = "https://github.com/valkey-io/valkey-search.git";
    ref = "refs/tags/1.3.0";
    rev = "e2f980371afd0b3cb68aab5beefcf714f8c744f4";
    shallow = true;
  };

  # Valkey Search depends on Google's HighwayHash, which is not packaged by
  # nixpkgs. Build only its static library; Valkey Search consumes its headers
  # and libhighwayhash.a.
  highwayhash = stdenv.mkDerivation {
    pname = "highwayhash";
    version = "unstable-2026-12-02";

    src = builtins.fetchGit {
      url = "https://github.com/google/highwayhash.git";
      ref = "refs/heads/master";
      rev = "f8381f3331d9c56a9792f9b4a35f61c41108c39e";
      shallow = true;
    };

    nativeBuildInputs = [ cmake ninja ];

    configurePhase = ''
      runHook preConfigure
      cmake -S . -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DBUILD_SHARED_LIBS=OFF
      runHook postConfigure
    '';

    buildPhase = ''
      runHook preBuild
      cmake --build build --target highwayhash --parallel "$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm644 build/libhighwayhash.a "$out/lib/libhighwayhash.a"
      mkdir -p "$out/include"
      cp -r highwayhash "$out/include/highwayhash"
      runHook postInstall
    '';

    doCheck = false;
    strictDeps = true;
  };

  dependencies = [
    abseil-cpp
    grpc
    protobuf
    re2
    gtest
    highwayhash
  ];

  # The upstream CMake files use find_package() and find_path() directly.
  # Include all split outputs so both CMake config files and headers are found.
  cmakePrefixPath =
    lib.concatStringsSep ":"
      (map toString (lib.concatMap lib.getOutputs dependencies));
in
stdenv.mkDerivation {
  pname = "valkey-search";
  version = "1.3.0";
  inherit src;

  strictDeps = true;

  nativeBuildInputs = [
    cmake
    ninja
    pkg-config
    grpc
    protobuf
  ];

  buildInputs = dependencies;

  # Upstream only looks for Google Benchmark when SAN_BUILD is exactly "no".
  # No tests or benchmarks are built for this module package.
  env.SAN_BUILD = "nix";

  configurePhase = ''
    runHook preConfigure
    cmake -S . -B build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DBUILD_UNIT_TESTS=OFF \
      -DWITH_SUBMODULES_SYSTEM=ON \
      -DCMAKE_PREFIX_PATH=\${lib.escapeShellArg cmakePrefixPath}
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    cmake --build build --target libsearch --parallel "$NIX_BUILD_CORES"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 build/libsearch.so "$out/lib/libsearch.so"
    runHook postInstall
  '';

  doCheck = false;

  meta = {
    description = "Valkey Search module";
    homepage = "https://github.com/valkey-io/valkey-search";
    license = lib.licenses.bsd3;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
