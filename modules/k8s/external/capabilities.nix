# What nixlab's apps need from the cluster they run on, as data: one entry
# per capability, read by the refusals (options.nix), the render's checks
# (render.nix, the exposure check in modules/vars/derived/network.nix) and
# the docs' table (docs/running-apps-on-your-cluster.md; a test checks the
# table names every capability and its setting).
#
#   title       what it's called in messages and the docs
#   what        what it is, one line
#   own         true: only nixlab's own cluster has it (its core, its
#               machines): with kubernetes.external, whatever needs it is
#               refused. false: any conformant cluster gives it, once
#               `setting` says how
#   setting     own = false: the setting that provides it on your cluster
#   uses        { settings; core; } -> [ { setting; fix; } ]: what in
#               vars.nix (settings; core: nixlab.core) needs
#               it (own = true: each one refused, with its fix). Needs only
#               the render knows (an app's exposure, its Secrets) are
#               checked there, naming the capability the same way
{ lib }:

let
  # The apps vars.nix turns on, with a setting their predicate picks out.
  appsWith =
    settings: setting: pred:
    lib.mapAttrsToList (n: _: "apps.${n}.${setting}") (
      lib.filterAttrs (_: a: a != null && (a.enable or false) && pred a) (settings.apps or { })
    );
  # Settings that are on.
  turnedOn =
    settings: names:
    lib.filter (n: lib.attrByPath (lib.splitString "." n ++ [ "enable" ]) false settings) names;
  # Each named setting with one fix: off.
  off = map (s: {
    setting = "${s}.enable";
    fix = "${s}.enable = false";
  });
  with' =
    fix:
    map (setting: {
      inherit setting fix;
    });
in
{
  # Any conformant cluster, once a setting says how.
  gitops = {
    title = "GitOps";
    what = "your Argo CD or Flux syncs the rendered branch: Argo CD from apps/ (the app-of-apps), Flux from flux-apps/";
    own = false;
    setting = "kubernetes.external.gitops";
    uses = _: [ ];
  };
  routes = {
    title = "Routes";
    what = "each app's HTTPRoute attaches to your Gateway API gateway for its exposure level (\"lan\" or \"public\"); TLS and who reaches that gateway are yours";
    own = false;
    setting = "kubernetes.external.gateways.<level>";
    uses = _: [ ];
  };
  storage = {
    title = "Storage";
    what = "every PersistentVolumeClaim on your storage class";
    own = false;
    setting = "kubernetes.external.storageClass";
    uses = _: [ ];
  };
  secrets = {
    title = "Secrets";
    what = "SOPS-encrypted Secrets your GitOps controller decrypts: Flux with its own SOPS support (a Secret sops-age in flux-system with your age key), Argo CD with KSOPS as a config management plugin named ksops";
    own = false;
    setting = "kubernetes.external.sops";
    uses = _: [ ];
  };
  isolation = {
    title = "Isolation";
    what = "each app's NetworkPolicies (networkPolicies.enable), letting in your gateway's pods: enforced where your cluster's network enforces NetworkPolicies";
    own = false;
    setting = "kubernetes.external.gateways.<level>.podNamespace";
    uses = _: [ ];
  };

  # Only nixlab's own cluster.
  sso = {
    title = "Single sign-on";
    what = "nixlab's identity provider (Authelia, Dex, Kanidm) and the apps' OIDC clients";
    own = true;
    uses =
      { settings, ... }:
      off (turnedOn settings [ "sso" ])
      ++ with' "leave it out (your apps' own logins)" (
        appsWith settings "sso" (a: (a.sso or null) == true)
      );
  };
  dns = {
    title = "DNS";
    what = "nixlab's DNS server (Pi-hole, AdGuard Home, Blocky, Technitium) and its records";
    own = true;
    uses = { settings, ... }: off (turnedOn settings [ "dns" ]);
  };
  vpn = {
    title = "VPN";
    what = "nixlab's WireGuard, and exposure = \"vpn\"";
    own = true;
    uses = { settings, ... }: off (turnedOn settings [ "vpn" ]);
  };
  certificates = {
    title = "Certificates";
    what = "nixlab's cert-manager and its issuers, Cloudflare's records and DDNS; your gateway's TLS is yours";
    own = true;
    uses =
      { settings, ... }:
      off (
        turnedOn settings [
          "certManager"
          "cloudflare"
        ]
      );
  };
  gateway = {
    title = "nixlab's gateway";
    what = "Traefik or Cilium's gateway, with the login in front of apps (auth), the edge proxy and the tunnel";
    own = true;
    uses =
      { settings, ... }:
      off (
        turnedOn settings [
          "ingress"
          "edge"
          "tunnel"
        ]
      )
      ++ with' "leave it out (your gateway's own authentication)" (
        appsWith settings "auth" (a: a.auth or false)
      );
  };
  layers = {
    title = "Cluster layers";
    what = "what nixlab installs cluster-wide on its own cluster: its GitOps controller, MetalLB, Longhorn, Cilium";
    own = true;
    uses =
      { settings, core }:
      off (
        turnedOn settings [
          "gitops"
          "metallb"
          "storage"
        ]
      )
      # (A stack that isn't k3s' own: core.network's core tier.)
      ++ lib.optional (core.network.stacks.${settings.network.stack}.tier != "core") {
        setting = "network.stack";
        fix = "leave it out (your cluster's network is its own)";
      };
  };
  monitoring = {
    title = "Monitoring";
    what = "nixlab's Prometheus, Alertmanager, Grafana and the status page";
    own = true;
    uses =
      { settings, ... }:
      off (
        turnedOn settings [
          "monitoring"
          "statusPage"
        ]
      );
  };
  backups = {
    title = "Backups";
    what = "Longhorn's backups and per-app backups (VolSync, the snapshot controller, the master's maintenance), and with them the runtime switch's handover";
    own = true;
    uses =
      { settings, ... }:
      off (
        turnedOn settings [
          "backups"
          "backups.apps"
        ]
      );
  };
  machines = {
    title = "Machines";
    what = "nixlab's nodes: native apps, NixOS images, the NAS, the UPS, Tailscale";
    own = true;
    uses =
      { settings, ... }:
      lib.optional (settings.nodes != { }) {
        setting = "nodes";
        fix = "leave them out: nixlab doesn't install or manage your cluster's machines";
      }
      ++ lib.optional (!settings.kubernetes.runsApps) {
        setting = "kubernetes.runsApps";
        fix = "leave it out";
      }
      ++ off (
        turnedOn settings [
          "nas"
          "ups"
          "tailscale"
        ]
      )
      ++ with' "leave it out (every app runs on your cluster)" (
        appsWith settings "runtime" (a: (a.runtime or null) == "native")
      )
      ++ with' "leave it out (an app without a Kubernetes side of its own can't run on your cluster)" (
        appsWith settings "nixosImage" (a: a.nixosImage or false)
      );
  };
}
