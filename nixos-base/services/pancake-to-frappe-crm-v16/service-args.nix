cfg: name: matrixSocketPath: [
  "--pancake-page-id"
  "%d/${cfg.systemd-credential-names.pancake-page-id}"
  "--pancake-page-access-token"
  "%d/${cfg.systemd-credential-names.pancake-page-access-token}"
  "--frappe-api-key"
  "%d/${cfg.systemd-credential-names.frappe-api-key}"
  "--frappe-api-secret"
  "%d/${cfg.systemd-credential-names.frappe-api-secret}"
  "--pancake-url"
  cfg.pancake-url
  "--frappe-url"
  cfg.frappe-url
  "--doctype"
  cfg.doctype
  "--external-id-field"
  cfg.external-id-field
  "--lead-source"
  cfg.lead-source
  "--date-received-field"
  cfg.date-received-field
  "--socket-path"
  cfg.socketPath
  "--state-dir"
  "."
  "--webhook-allowed-ips"
  (builtins.concatStringsSep "," cfg.webhook-allowed-ips)
  "--matrix-socket"
  matrixSocketPath
  "--matrix-totp-secret"
  "%d/${cfg.systemd-credential-names.matrix-totp-secret}"
  "--instance"
  name
] ++ (if cfg.duplicate-older-than == null then [] else [
  "--duplicate-older-than"
  cfg.duplicate-older-than
])
