# Running nixlab's Apps on Your Own Cluster

This page is for you if you already run a Kubernetes cluster - k3s, Talos, a managed one - with your own Argo CD or Flux, a Gateway API gateway and a storage class, and you want nixlab's catalog apps on it without nixlab taking over your machines. nixlab then renders only its app layer: the catalog apps and your own `apps/`, the same render CI pushes to the rendered branch for nixlab's own clusters. Your GitOps controller syncs it, the apps' routes attach to your gateways, their volumes land on your storage class. nixlab installs nothing else: no k3s, no nodes, none of its own core (DNS, VPN, single sign-on, monitoring, backups).

> **See also:** [Coming From Kubernetes](./coming-from-kubernetes.md) for moving a cluster to nixlab altogether (nixlab's own nodes, its whole platform).

## The settings

In `vars.nix`, `kubernetes.external` describes your cluster, and `nodes` stays empty:

```nix
{
  # ... username, domain, gitRepository, renderedBranch as usual
  nodes = { };

  kubernetes.external = {
    enable = true;
    gitops = "flux"; # or "argocd": the controller that syncs the rendered branch
    # Your Gateway API gateways, one per exposure level an app can have.
    gateways = {
      lan = { name = "internal"; namespace = "gateways"; };
      public = { name = "public"; namespace = "gateways"; sectionName = "https"; };
    };
    storageClass = "longhorn"; # kubectl get storageclass
    sops = true; # your controller decrypts SOPS Secrets (below)
    namespaceLabels."example.org/team" = "homelab"; # your conventions, on every app's namespace
  };

  # nixlab's own layers stay off (the template turns some of them on).
  ingress.enable = false;
  certManager.enable = false;
  dns.enable = false;
  vpn.enable = false;
  cloudflare.enable = false;

  apps.vaultwarden.enable = true;
}
```

Each gateway can also say where its pods run (`podNamespace`, when they aren't in the Gateway's own namespace, as with Envoy Gateway): each app's NetworkPolicy lets them in. All settings: [Settings Reference](./options/platform.md), `kubernetes.external`.

## How it reaches your cluster

1. `nixlab render` shows what will be deployed; CI renders it into the rendered branch on every push to main, as for any lab.
2. Point your controller at the rendered branch, once:
   - **Flux:** `kubectl apply -f flux-apps/` from the rendered branch. It holds a GitRepository (`nixlab`, in `flux-system`) and a Kustomization per app; from then on Flux keeps it in sync itself.
   - **Argo CD:** an Application for the path `apps/` of the rendered branch (the app-of-apps); it creates an Application per app.
3. Each app's route is an HTTPRoute attached to your gateway for its level (`apps.<name>.exposure`, the catalog's default otherwise). TLS, and who reaches each gateway, are your gateway's business: nixlab's `lan` allow-list is part of its own gateway, so on your cluster "lan" means "through the gateway you named for lan".

**Secrets:** apps whose Secrets nixlab generates or you set (`nixlab secrets`) get them SOPS-encrypted in the render, as on nixlab's own cluster. Your controller decrypts them with your lab's age key: Flux with its own SOPS support (a Secret `sops-age` in `flux-system`, key `age.agekey`), Argo CD with [KSOPS](https://github.com/viaduct-ai/kustomize-sops) as a config management plugin named `ksops`. Once it does, set `kubernetes.external.sops = true`; until then such apps are refused.

## What works where

What nixlab's apps need is data (`modules/k8s/external/capabilities.nix`). The first group works on any conformant cluster once a setting says how; the second only exists on nixlab's own cluster, and anything that needs it is refused when the lab is evaluated, with the setting and the fix - never half-rendered.

| Capability | On your cluster | What it is |
|---|---|---|
| GitOps | `kubernetes.external.gitops` | your Argo CD or Flux syncs the rendered branch |
| Routes | `kubernetes.external.gateways.<level>` | each app's HTTPRoute on your Gateway API gateway for its level (`lan`, `public`) |
| Storage | `kubernetes.external.storageClass` | every PersistentVolumeClaim on your storage class |
| Secrets | `kubernetes.external.sops` | SOPS-encrypted Secrets your controller decrypts |
| Isolation | `kubernetes.external.gateways.<level>.podNamespace` | each app's NetworkPolicies, letting your gateway's pods in (enforced where your cluster's network enforces them) |
| Single sign-on | nixlab's own cluster only | the identity provider and the apps' OIDC clients (`sso.enable`, `apps.<name>.sso`) |
| DNS | nixlab's own cluster only | nixlab's DNS server and its records (`dns.enable`) |
| VPN | nixlab's own cluster only | WireGuard, and `exposure = "vpn"` (`vpn.enable`) |
| Certificates | nixlab's own cluster only | cert-manager, its issuers, Cloudflare's records and DDNS (`certManager.enable`, `cloudflare.enable`) |
| nixlab's gateway | nixlab's own cluster only | Traefik or Cilium's gateway, the login in front of apps (`apps.<name>.auth`), the edge proxy, the tunnel |
| Cluster layers | nixlab's own cluster only | its own GitOps controller, MetalLB, Longhorn, Cilium (`gitops.enable`, `metallb.enable`, `storage.enable`, `network.stack`) |
| Monitoring | nixlab's own cluster only | Prometheus, Alertmanager, Grafana, the status page (`monitoring.enable`, `statusPage.enable`) |
| Backups | nixlab's own cluster only | Longhorn's backups and per-app backups, and the runtime switch's handover (`backups.enable`, `backups.apps.enable`) |
| Machines | nixlab's own cluster only | nodes, native apps, NixOS images, the NAS, the UPS, Tailscale; `nixlab install`, `add-node`, `grow` and the other machine commands refuse |

Back your volumes up with what your cluster already uses (Velero, your storage's snapshots): nixlab's per-app backups need its own cluster.

## Tested

Unit-tested (the render: the apps and nothing of nixlab's core, routes with your gateways' parentRefs, volumes on your storage class, your namespace labels; every refusal above; the machine commands refusing). `vm-external-cluster` applies the render of one app with kubectl to a plain k3s (nixpkgs' own, none of nixlab's node setup) that has a Gateway API gateway: the app runs, its volume binds on k3s' storage class, and it answers through that gateway. Argo CD and Flux syncing it aren't part of that test yet: what they apply is the same render.
