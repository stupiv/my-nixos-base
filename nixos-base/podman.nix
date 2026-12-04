{
  virtualisation.podman.autoPrune.enable = true;
  virtualisation.podman.defaultNetwork.settings = {
    dns_enabled = true;
    ipv6_enabled = true;
    subnets = [
      {
        subnet = "10.88.0.0/16";
        gateway = "10.88.0.1";
      }
      {
        subnet = "fd00::/64";
        gateway = "fd00::1";
      }
    ];
  };
}
