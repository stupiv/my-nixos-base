cfg: instance: [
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
  instance.socketPath
  "--state-dir"
  instance.stateDir
  "--webhook-allowed-ips"
  (builtins.concatStringsSep "," cfg.webhook-allowed-ips)
]
