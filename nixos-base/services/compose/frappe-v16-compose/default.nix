{
  imports = [
    # ./unmaintained
    # ./bench-init.sh
    # ./bench-readonly.sh
    # ./check-create-site-dependencies.py
    # ./check-migrate-dependencies.py
    # ./configurator.sh
    ./features/crm-note-column/default.nix
    ./frappe.nix
    ./mariadb.nix
    ./netns.nix
    ./nixos-container.nix
    ./options.nix
    ./proxy-compose.nix
    ./squid.nix
    ./valkey.nix
  ];
}
