{
  config,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.myOpt.dnscrypt;
in {
  options.myOpt.dnscrypt = {
    enable = mkOption {
      type = types.bool;
      default = true;
    };
    ipv6.disable = mkOption {
      type = types.bool;
    };
    filter = mkOption {
      type = types.lines;
      default = '''';
    };
    readinessCheck = {
      enable = mkOption {
        type = types.bool;
        default = true;
      };
      timeout = mkOption {
        type = types.ints.positive;
        default = 60;
      };
      retrySleep = mkOption {
        type = types.ints.positive;
        default = 1;
      };
    };
  };

  config = mkIf (cfg.enable) {
    networking.networkmanager.dns = "none"; # OPTIONAL. default networkmanager listens on udp 0.0.0.0:53

    # See https://nixos.wiki/wiki/Encrypted_DNS
    services.dnscrypt-proxy = {
      enable = true;
      # See https://github.com/DNSCrypt/dnscrypt-proxy/blob/master/dnscrypt-proxy/example-dnscrypt-proxy.toml
      settings = {
        sources.public-resolvers = {
          urls = [
            "https://raw.githubusercontent.com/DNSCrypt/dnscrypt-resolvers/master/v3/public-resolvers.md"
            "https://download.network.info/resolvers-list/v3/public-resolvers.md"
          ];
          minisign_key = "RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3"; # See https://github.com/DNSCrypt/dnscrypt-resolvers/blob/master/v3/public-resolvers.md
          cache_file = "/var/lib/dnscrypt-proxy/public-resolvers.md";
        };

        block_ipv6 = cfg.ipv6.disable;
        ipv6_servers = true;
        listen_addresses = ["127.0.0.1:53" "[::1]:53"];
        # listen_addresses = ["[::]:53"]; # This will cause podman dns to fail.

        require_dnssec = true;
        require_nolog = false;
        require_nofilter = true;
        blocked_names.blocked_names_file = pkgs.writeText "filter.txt" cfg.filter;
      };
    };

    systemd.services.dnscrypt-proxy-ready = mkIf cfg.readinessCheck.enable {
      requires = ["dnscrypt-proxy.service"];
      after = ["dnscrypt-proxy.service"];
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = cfg.readinessCheck.timeout + 30;
        ExecStart = pkgs.writeShellScript "dnscrypt-proxy-ready" ''
          export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.dig]}:$PATH
          end=$(($(date +%s) + ${toString cfg.readinessCheck.timeout}))
          until dig +time=2 +tries=1 @127.0.0.1 example.com >/dev/null 2>&1; do
            if [ "$(date +%s)" -ge "$end" ]; then
              exit 1
            fi
            sleep ${toString cfg.readinessCheck.retrySleep}
          done
        '';
      };
    };
  };
}
