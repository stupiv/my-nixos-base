{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  ninja,
  pkg-config,
  git,
  grpc,
  protobuf,
  abseil-cpp,
  gtest,
  openssl,
  zlib,
  c-ares,
  re2,
  binutils,
  valkey,
  runCommand,
}:
let
  staticLibrary = package:
    package.overrideAttrs (previous: {
      cmakeFlags = (previous.cmakeFlags or []) ++ [
        "-DBUILD_SHARED_LIBS=OFF"
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON"
      ];
    });

  staticGtest = staticLibrary gtest;
  staticAbseil = staticLibrary (abseil-cpp.overrideAttrs (previous: {
    buildInputs = (previous.buildInputs or []) ++ [ staticGtest ];
    doCheck = false;
  }));
  staticProtobuf = staticLibrary ((protobuf.override {
    abseil-cpp = staticAbseil;
    gtest = staticGtest;
    enableShared = false;
  }).overrideAttrs (_: {
    doCheck = false;
  }));
  staticRe2 = staticLibrary ((re2.override {
    abseil-cpp = staticAbseil;
  }).overrideAttrs (previous: {
    cmakeFlags = (previous.cmakeFlags or []) ++ [
      "-DRE2_USE_ICU=OFF"
      "-DRE2_BUILD_TESTING=OFF"
    ];
    propagatedBuildInputs = (previous.propagatedBuildInputs or []) ++ [ staticAbseil ];
    doCheck = false;
  }));
  staticGrpc = staticLibrary (grpc.override {
    abseil-cpp = staticAbseil;
    protobuf = staticProtobuf;
    re2 = staticRe2;
  });

  src = builtins.fetchGit {
    url = "https://github.com/valkey-io/valkey-search.git";
    ref = "refs/tags/1.3.0";
    rev = "e2f980371afd0b3cb68aab5beefcf714f8c744f4";
    shallow = true;
  };

  icu = stdenv.mkDerivation {
    pname = "valkey-search-icu";
    version = "76.1";
    inherit src;
    sourceRoot = "source/third_party/icu/source";
    configureFlags = [
      "--enable-static"
      "--disable-shared"
      "--with-data-packaging=static"
      "--disable-extras"
      "--disable-icuio"
      "--disable-layout"
      "--disable-tests"
      "--disable-samples"
      "--enable-tools"
    ];
    CFLAGS = "-O2 -fPIC";
    CXXFLAGS = "-O2 -fPIC";
    makeFlags = [ "PKGDATA_MODE=static" ];
    enableParallelBuilding = true;
  };

  highwayhash = stdenv.mkDerivation {
    pname = "highwayhash";
    version = "unstable-2024-04-18";
    src = fetchFromGitHub {
      owner = "google";
      repo = "highwayhash";
      rev = "f8381f3331d9c56a9792f9b4a35f61c41108c39e";
      hash = "sha256-h1zZChOPTHp1mYIt5UOUKyze8hS4kOTZ1GUtb2yPKIQ=";
    };
    nativeBuildInputs = [ cmake ninja ];
    cmakeFlags = [
      "-DCMAKE_BUILD_TYPE=Release"
      "-DBUILD_SHARED_LIBS=OFF"
      "-DCMAKE_POSITION_INDEPENDENT_CODE=ON"
    ];
    ninjaFlags = [ "highwayhash" ];
    installPhase = ''
      install -Dm644 libhighwayhash.a "$out/lib/libhighwayhash.a"
      mkdir -p "$out/include/highwayhash"
      cp ../highwayhash/*.h "$out/include/highwayhash/"
    '';
  };

  dependencies = [
    staticGrpc
    staticProtobuf
    staticAbseil
    staticGtest
    openssl
    zlib
    c-ares
    staticRe2
    highwayhash
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "valkey-search";
  version = "1.3.0";
  inherit src;

  strictDeps = true;
  nativeBuildInputs = [
    cmake
    ninja
    pkg-config
    git
    staticGrpc
    staticProtobuf
    binutils
  ];
  buildInputs = dependencies;

  postPatch = ''
    substituteInPlace submodules/CMakeLists.txt \
      --replace-fail 'file(READ "/etc/os-release" OS_RELEASE)' \
      'set(OS_RELEASE "NAME=NixOS")'
    substituteInPlace cmake/Modules/linux_utils.cmake \
      --replace-fail 'target_link_libraries(absl::all INTERFACE ''${ABSL_TARGET})' \
      'if(TARGET ''${ABSL_TARGET})
        target_link_libraries(absl::all INTERFACE ''${ABSL_TARGET})
      endif()'
  '';

  preConfigure = ''
    mkdir -p build/icu
    ln -s ${icu} build/icu/install
  '';

  cmakeFlags = [
    "-DCMAKE_BUILD_TYPE=Release"
    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"
    "-DBUILD_UNIT_TESTS=OFF"
    "-DWITH_SUBMODULES_SYSTEM=ON"
  ];
  ninjaFlags = [ "libsearch" ];

  installPhase = ''
    install -Dm755 libsearch.so "$out/lib/libsearch.so"
    install -Dm644 ../LICENSE "$out/share/licenses/valkey-search/LICENSE"
    if readelf -d "$out/lib/libsearch.so" | grep NEEDED | grep -E 'lib(absl|grpc|protobuf|stdc\\+\\+|re2|gtest)'; then
      exit 1
    fi
  '';

  doCheck = false;

  passthru.tests.native = runCommand "valkey-search-native-test" {
    nativeBuildInputs = [ valkey ];
  } ''
    socket="$TMPDIR/valkey.sock"
    trap 'status=$?; valkey-cli -s "$socket" shutdown nosave >/dev/null 2>&1 || true; if test "$status" -ne 0; then cat "$TMPDIR/valkey.log"; fi' EXIT
    valkey-server --port 0 --unixsocket "$socket" --save "" --appendonly no \
      --daemonize yes --pidfile "$TMPDIR/valkey.pid" --logfile "$TMPDIR/valkey.log" \
      --loadmodule ${finalAttrs.finalPackage}/lib/libsearch.so
    for attempt in $(seq 1 30); do
      if valkey-cli -s "$socket" ping >/dev/null 2>&1; then break; fi
      sleep 1
    done
    test "$(valkey-cli -s "$socket" -e ping)" = PONG
    test "$(valkey-cli -s "$socket" -e FT.CREATE smoke ON HASH PREFIX 1 doc: SCHEMA title TEXT)" = OK
    test "$(valkey-cli -s "$socket" -e HSET doc:1 title hello)" = 1
    result="$(valkey-cli -s "$socket" --raw -e FT.SEARCH smoke hello NOCONTENT)"
    test "$result" = "$(printf '1\\ndoc:1')"
    touch "$out"
  '';

  meta = {
    description = "Valkey Search module";
    homepage = "https://github.com/valkey-io/valkey-search";
    license = lib.licenses.bsd3;
    platforms = lib.platforms.linux;
  };
})
