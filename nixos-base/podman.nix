{
  config,
  lib,
  ...
}:
with lib; let
  settings = config.virtualisation.podman.defaultNetwork.settings;
  listen = config.services.dnscrypt-proxy.settings.listen_addresses or [];
  endpoint = addr: builtins.match "(.*):([0-9]+)" addr;
  canonical = addr: let
    parsed = builtins.tryEval (lib.network.ipv6.fromString addr).address;
  in
    if parsed.success then parsed.value else addr;
  gateways = map (subnet: canonical subnet.gateway) (settings.subnets or []);
  host = addr: canonical (replaceStrings ["[" "]"] ["" ""] (head (endpoint addr)));
  occupies = addr: endpoint addr != null && elemAt (endpoint addr) 1 == "53" && (elem (host addr) gateways || elem (host addr) ["*" "0.0.0.0" "::"]);
in {
  virtualisation.podman.autoPrune.enable = true;
  virtualisation.podman.defaultNetwork.settings = {
    dns_enabled = true;
    ipv6_enabled = true;
    subnets = [
      {
        subnet = "172.25.0.0/16";
        gateway = "172.25.0.1";
      }
      {
        subnet = "fda4:8a96:3871::/64";
        gateway = "fda4:8a96:3871::1";
      }
    ];
  };
  assertions = [
    {
      assertion = !(config.virtualisation.podman.enable && (settings.dns_enabled or false) && config.services.dnscrypt-proxy.enable) || !any occupies listen;
      message = "dnscrypt-proxy listen_addresses (${concatStringsSep ", " listen}) must not occupy port 53 on the podman network gateways (${concatStringsSep ", " gateways}), which aardvark-dns binds.";
    }
  ];
}
