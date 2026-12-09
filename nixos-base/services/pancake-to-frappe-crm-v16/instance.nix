name: {
  serviceName = "pancake-to-frappe-crm-v16-${name}";
  stateDir = "/var/lib/pancake-to-frappe-crm-v16/${name}";
  socketPath = "/run/pancake-to-frappe-crm-v16-${name}/webhook.sock";
  credentialKey = "pancake-to-frappe-crm-v16/${name}";
  userName = "p2f-${name}";
}
