# The external routes (vars.nix routes.<name>: ./routes.nix) as the gateway
# reads them, from the evaluated settings: each { name; host; exposure;
# vpnGroups; auth; setting; address; port; tls; }, its level resolved
# (exposure.of, as an app's), tls null for plain HTTP, else { serverName;
# skipVerify; }. native.nix serves them with Caddy, ./routes.nix renders
# them for Kubernetes.
{ lib }:

rec {
  # Where one is reached: its host, else <name>.<domain>.
  hostOf =
    domain: name: r:
    if r.host != null then r.host else "${name}.${domain}";

  routesOf =
    settings:
    lib.mapAttrsToList (
      name: r:
      let
        host = hostOf settings.domain name r;
      in
      {
        inherit name host;
        exposure = settings._nixlab.derived.exposure.of host r.exposure;
        inherit (r)
          vpnGroups
          auth
          address
          port
          ;
        setting = "routes.${name}.exposure";
        tls =
          if r.scheme == "https" then
            {
              serverName = r.tlsServerName;
              skipVerify = r.insecureSkipVerify;
            }
          else
            null;
      }
    ) settings.routes;
}
