{config, ...}: {
  assertions = [
    {
      assertion = config.services.keycloak.settings.health-enabled;
      message = "Keycloak health checks must be enabled.";
    }
    {
      assertion = config.services.keycloak.settings.metrics-enabled;
      message = "Keycloak metrics must be enabled for the database health check.";
    }
    {
      assertion = config.services.keycloak.settings.http-management-health-enabled;
      message = "Keycloak health checks must remain on the management interface.";
    }
    {
      assertion = builtins.elem config.services.keycloak.settings.http-management-host ["127.0.0.1" "::1" "localhost"];
      message = "The Keycloak management interface must bind to loopback.";
    }
    {
      assertion = config.services.keycloak.settings.http-management-scheme == "http";
      message = "The Keycloak management interface must use HTTP for the local readiness probe.";
    }
  ];
}
