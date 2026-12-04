{
  lib,
  stdenv,
  autoPatchelfHook,
  dockerTools,
  jq,
  gnutar,
  gnugrep,
  openssl,
  zlib,
  c-ares,
  systemd,
  valkey,
  runCommand,
}:
let
  isAarch64 = stdenv.hostPlatform.isAarch64;
  image = dockerTools.pullImage {
    imageName = "valkey/valkey-bundle";
    imageDigest = "sha256:cc210fe648eea982a9b3d76c429859ca150e2b653aa9b3cd81e58c9b49940404";
    hash =
      if isAarch64
      then "sha256-r8xip8wft0cYYVaDyqCAv59LaWS8wVdMUE878yFteUY="
      else "sha256-0gTEhmo6aDucCPXzDtKZ9k7RMqku84P+kMBQXwxSmJI=";
    finalImageName = "valkey/valkey-bundle";
    finalImageTag = "9.2.0-trixie";
    os = "linux";
    arch = if isAarch64 then "arm64" else "amd64";
  };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "valkey-search";
  version = "1.3.0";

  src = image;
  dontUnpack = true;

  nativeBuildInputs = [
    autoPatchelfHook
    gnutar
    jq
    gnugrep
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    openssl
    zlib
    c-ares
    systemd
  ];

  installPhase = ''
    runHook preInstall

    imageRoot="$TMPDIR/image"
    mkdir -p "$imageRoot" "$out/lib"
    tar -xf "$src" -C "$imageRoot"

    layer="$(
      jq -r '.[0].Layers[]' "$imageRoot/manifest.json" |
        tac |
        while IFS= read -r layer; do
          if tar -tf "$imageRoot/$layer" |
            grep -Fxq 'usr/lib/valkey/libsearch.so'; then
            printf '%s\n' "$layer"
            break
          fi
        done
    )"

    if [ -z "$layer" ]; then
      echo "libsearch.so was not found in the Valkey Bundle image" >&2
      exit 1
    fi

    tar -xOf "$imageRoot/$layer" usr/lib/valkey/libsearch.so \
      > "$out/lib/libsearch.so"

    chmod 755 "$out/lib/libsearch.so"
    test -s "$out/lib/libsearch.so"
    runHook postInstall
  '';

  doCheck = false;

  passthru = {
    minimumValkeyVersion = "9.1.0";

    tests.native = runCommand "valkey-search-native-test" {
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
    test "$result" = "$(printf '1\ndoc:1')"
    touch "$out"
    '';
  };

  meta = {
    description = "Valkey Search module extracted from the official Valkey Bundle image";
    homepage = "https://github.com/valkey-io/valkey-search";
    license = lib.licenses.bsd3;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
})
