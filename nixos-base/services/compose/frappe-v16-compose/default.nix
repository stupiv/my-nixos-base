{
  imports = [
    ./frappe-compose.nix
    ./mariadb.nix
    ./netns.nix
    ./options.nix
    ./proxy-compose.nix
    ./squid.nix
    ./valkey.nix
  ];
}
