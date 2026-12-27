# External routes (vars.nix routes.<name>): the gateway in front of a
# service that runs outside the lab - the old Docker box, a NAS's own web
# UI, an LXC on Proxmox - at https://<name>.<domain>, with the lab's
# certificate, its DNS name, an exposure level (and vpnGroups) and the
# login (auth = true), exactly as an app's route has them: the same route
# list, so every consumer of the gateway's routes (the DNS records, DDNS,
# the VPN's sites, the login) sees it without knowing it's not an app.
#   natively     a Caddy site (../native.nix routes, ./caddy), reverse_proxy
#                to address:port
#   Kubernetes   a Service without a selector and an EndpointSlice at
#                address:port (as native apps' are: modules/k8s/native-apps.nix),
#                routed like an app (lib/apps/common.nix routeFor); with
#                scheme = "https", a BackendTLSPolicy (the Gateway API's
#                own) checking its certificate against the system's CAs
# Moving it over is the next step: delete the route and enable the app of
# the same name in one change (the two together are refused, below).
#
# A module of nixlab's top-level evaluation (modules/top-level.nix): its
# settings (nixlab.modules.vars.gateway, beside ./options.nix's) and its
# Kubernetes objects (nixlab.modules.nixidy.gateway, beside
# ./dispatcher.nix's).
{
  nixlab.modules.vars.gateway =
    {
      lib,
      config,
      nixlab,
      ...
    }:

    let
      inherit (lib) mkOption types;
      inherit (nixlab) net names;
      d = config._nixlab.derived;
      hostOf = name: r: if r.host != null then r.host else "${name}.${config.domain}";
      checks =
        name: r:
        let
          what = "routes.${name}";
          level = d.exposure.of (hostOf name r) r.exposure;
        in
        map (message: {
          assertion = false;
          inherit message;
        }) (d.exposure.errors what level ++ d.exposure.vpnGroupErrors what level r.vpnGroups)
        ++ [
          {
            assertion = names.isDnsLabel name;
            message = "${what}: the name is its namespace and its Service on Kubernetes: lowercase letters, digits and '-' (like \"oldbox\")";
          }
          {
            assertion = !((config.apps.${name} or null) != null && config.apps.${name}.enable);
            message = "${what}: apps.${name} is on too. That's the \"move it over\" step: delete routes.${name} in the same change that enables apps.${name}, so the app takes over its name (docs: Coming from Docker Compose, Adopt step by step).";
          }
          {
            assertion = !(lib.elem name (lib.attrValues d.namespaces));
            message = "${what}: \"${name}\" is one of nixlab's own namespaces: name the route something else (host sets where it's reached).";
          }
          {
            assertion = !d.kube || net.isIPv4 r.address;
            message = "${what}: on Kubernetes the gateway reaches it through an EndpointSlice, which takes an address: set address to its IPv4 address (like 192.168.1.50), not \"${r.address}\".";
          }
          {
            assertion = r.tlsServerName == null && !r.insecureSkipVerify || r.scheme == "https";
            message = "${what}: tlsServerName and insecureSkipVerify are for an upstream that speaks HTTPS: set scheme = \"https\", or remove them.";
          }
          {
            assertion = !d.kube || r.scheme != "https" || r.tlsServerName != null;
            message = "${what}: scheme = \"https\" on Kubernetes needs tlsServerName, the name its certificate is for: the gateway checks it (BackendTLSPolicy), and an address isn't one.";
          }
          {
            assertion = !d.kube || !r.insecureSkipVerify;
            message = "${what}: insecureSkipVerify isn't available on Kubernetes: the Gateway API has no way to skip checking an upstream's certificate. Give it one your system's CAs trust (and tlsServerName), or use scheme = \"http\".";
          }
        ];
    in
    {
      options.routes = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              address = mkOption {
                type = types.str;
                example = "192.168.1.50";
                description = "Where it runs, outside the lab: an IPv4 address (on Kubernetes, only that), or natively a name too.";
              };
              port = mkOption {
                type = types.port;
                example = 8000;
                description = "The port it listens on there.";
              };
              scheme = mkOption {
                type = types.enum [
                  "http"
                  "https"
                ];
                default = "http";
                description = "How the gateway talks to it: \"http\", or \"https\" (its certificate checked against the system's CAs, for tlsServerName).";
              };
              tlsServerName = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "With scheme = \"https\": the name its certificate is for, when it isn't address (needed on Kubernetes).";
              };
              insecureSkipVerify = mkOption {
                type = types.bool;
                default = false;
                description = "With scheme = \"https\": don't check its certificate at all (a self-signed one), natively only. Anyone between the gateway and it could read and change the traffic.";
              };
              host = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "Where it's reached (default <name>.<domain>).";
              };
              exposure = mkOption {
                type = types.nullOr (
                  types.enum [
                    "public"
                    "lan"
                    "vpn"
                  ]
                );
                default = null;
                description = "Who can reach it, as an app's exposure: \"public\", \"lan\" (your LAN and the VPN) or \"vpn\" (only VPN users). Default: \"public\" for a host under one of edge.domains, else \"lan\".";
              };
              vpnGroups = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                example = [ "family" ];
                description = "With exposure = \"vpn\": only the users of these VPN groups get in. Default: every VPN user.";
              };
              auth = mkOption {
                type = types.bool;
                default = false;
                description = "The login in front of it, as an app's auth = true (vars.nix auth: only auth.allowedEmails get in).";
              };
            };
          }
        );
        default = { };
        example = lib.literalExpression ''{ oldbox = { address = "192.168.1.50"; port = 8000; }; }'';
        description = "Services that run outside the lab, served by its gateway at https://<name>.<domain> (HTTPS, a DNS name, an exposure level, the login), on Kubernetes or natively.";
      };

      options._nixlab.derived.routes = mkOption {
        type = types.listOf types.raw;
        readOnly = true;
        internal = true;
        description = "The external routes (routes.<name>), each { name; host; exposure; vpnGroups; auth; setting; address; port; tls; }: its level resolved, tls null for plain HTTP, else { serverName; skipVerify; }.";
      };

      config = {
        _nixlab.derived.routes = lib.mapAttrsToList (
          name: r:
          let
            host = hostOf name r;
          in
          {
            inherit name host;
            exposure = d.exposure.of host r.exposure;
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
        ) config.routes;
        assertions = lib.concatLists (lib.mapAttrsToList checks config.routes);
      };
    };

  # On Kubernetes: each route's Service (no selector), its EndpointSlice at
  # the outside address, its BackendTLSPolicy (https), its HTTPRoute
  # (routeFor: the listener, the certificate, the lan allow-list, the
  # login's middleware); natively none (Caddy serves it: ../native.nix).
  nixlab.modules.nixidy.gateway =
    {
      lib,
      config,
      ...
    }:

    let
      inherit (config.nixlab.top) lab;
      vars = lab.settings._nixlab.derived;
      nixlab = lab.library;
      inherit (vars) routes;
      objects =
        r:
        let
          labels."app.kubernetes.io/name" = r.name;
          portName = if r.tls != null then "https" else "http";
          ports = [
            {
              name = portName;
              inherit (r) port;
              protocol = "TCP";
            }
          ];
        in
        [
          {
            apiVersion = "v1";
            kind = "Service";
            metadata = {
              inherit (r) name;
              namespace = r.name;
              inherit labels;
            };
            # No selector: its endpoint is outside the cluster (below).
            spec.ports = map (p: p // { targetPort = p.port; }) ports;
          }
          {
            apiVersion = "discovery.k8s.io/v1";
            kind = "EndpointSlice";
            metadata = {
              name = "${r.name}-external";
              namespace = r.name;
              labels = labels // {
                "kubernetes.io/service-name" = r.name;
                "endpointslice.kubernetes.io/managed-by" = "nixlab";
              };
            };
            addressType = "IPv4";
            inherit ports;
            endpoints = [
              {
                addresses = [ r.address ];
                conditions.ready = true;
              }
            ];
          }
        ]
        ++ lib.optional (r.tls != null) {
          apiVersion = "gateway.networking.k8s.io/v1";
          kind = "BackendTLSPolicy";
          metadata = {
            inherit (r) name;
            namespace = r.name;
            annotations."argocd.argoproj.io/sync-options" = "SkipDryRunOnMissingResource=true";
          };
          spec = {
            targetRefs = [
              {
                group = "";
                kind = "Service";
                inherit (r) name;
              }
            ];
            validation = {
              hostname = r.tls.serverName;
              wellKnownCACertificates = "System";
            };
          };
        }
        ++ (routing r).objects;
      # Its route, as an app's (lib/apps/common.nix routeFor), to its
      # Service; auth = true: through the login, as native apps' (and
      # nixlab.webApp's).
      routing =
        r:
        let
          backend = {
            inherit (r) name port;
          };
        in
        nixlab.routeFor {
          inherit (r)
            name
            host
            exposure
            vpnGroups
            setting
            ;
          namespace = r.name;
          inherit backend;
          labels."app.kubernetes.io/name" = r.name;
          rules = [
            (
              {
                backendRefs = [ backend ];
              }
              // lib.optionalAttrs r.auth {
                filters = [
                  {
                    type = "ExtensionRef";
                    extensionRef = {
                      group = "traefik.io";
                      kind = "Middleware";
                      name = "nixlab-auth";
                    };
                  }
                ];
              }
            )
          ];
        };
      key = r: "${r.name}/${r.name}";
      # An app at the same host, or a native app of the same name (your own
      # apps/: the catalog's are vars.nix's own check).
      clashes =
        r:
        lib.filter (k: k != key r && lib.elem r.host config.nixlab.gateway.exposures.${k}.hosts) (
          lib.attrNames config.nixlab.gateway.exposures
        )
        ++ lib.optional (config.nixlab.nativeApps ? ${r.name}) r.name;
    in
    {
      config = lib.mkMerge [
        (lib.mkIf vars.kube {
          applications = lib.listToAttrs (
            map (
              r:
              lib.nameValuePair r.name {
                namespace = r.name;
                assertions = [
                  {
                    assertion = clashes r == [ ];
                    message = "nixlab: routes.${r.name} (${r.host}) and ${lib.concatStringsSep ", " (clashes r)} are both there. Moving it over to nixlab is deleting routes.${r.name} in the same change that adds the app.";
                  }
                ];
                yamls = map builtins.toJSON (objects r);
              }
            ) routes
          );
          nixlab.gateway.exposures = lib.mkMerge (
            map (r: lib.mapAttrs (_: e: e // { backendTls = r.tls; }) (routing r).gateway.exposures) routes
          );
        })
        # Behind the login (modules/k8s/apps/auth.nix): on Kubernetes its
        # middleware in the route's namespace, natively the login's Secret
        # (Caddy and oauth2-proxy are the gateway node's), as a native app's.
        {
          nixlab.auth.apps = lib.listToAttrs (
            map (
              r:
              lib.nameValuePair r.name {
                inherit (r) exposure;
                namespace = r.name;
              }
            ) (lib.filter (r: r.auth) routes)
          );
        }
      ];
    };
}
