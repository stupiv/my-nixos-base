{
  imports = [
    ./compose
    ./frappe-crm-note-field
    ./sleep-on-idle
    ./caddy.nix
    ./camofox-browser-oci.nix
    ./cloudflared.nix
    # ./default.nix
    ./fastcrw.nix
    ./hermes-agent.nix
    ./keycloak.nix
    ./mariadb.nix
    ./message-to-matrix
    ./netns.nix
    ./open-webui.nix
    ./pancake-to-frappe-crm-v16
    ./postgresql.nix
    ./proxy-compose.nix
    ./rclone-automount.nix
    ./searxng.nix
    ./set-env-vars.nix
    ./socat-oci.nix
    ./squid.nix
    ./systemd-socket-proxyd.nix
    ./valkey.nix
  ];
}
