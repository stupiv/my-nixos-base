cfg: name: matrixSocketPath: [
  "--credentials"
  "%d/credentials.json"
  "--pancake-url"
  cfg.pancake-url
  "--frappe-url"
  cfg.frappe-url
  "--doctype"
  cfg.doctype
  "--external-id-field"
  cfg.external-id-field
  "--socket-path"
  cfg.socketPath
  "--state-dir"
  cfg.stateDir
  "--webhook-allowed-ips"
  (builtins.concatStringsSep "," cfg.webhook-allowed-ips)
  "--matrix-socket"
  matrixSocketPath
  "--matrix-totp-secret"
  "%d/matrix-totp-secret"
  "--instance"
  name
]
