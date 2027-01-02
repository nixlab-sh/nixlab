# Platform layers and GitOps

The optional layers of the platform (all on by default) and how manifests reach the cluster. All of these go in `vars.nix`.

<!-- Generated from modules/vars/options.nix (nix build .#options-doc): don't edit by hand. -->

<a id="gitRepository"></a>
- **`gitRepository`**: This repository's URL: CI renders the manifests into renderedBranch, which the cluster syncs from. With gitServer.enable, the nodes and the cluster read the lab-hosted copy instead, mirrored from here (it may then be left out: a lab that never had one).
  <br>*null or string*, default `null`
<a id="renderedBranch"></a>
- **`renderedBranch`**: The branch the rendered manifests are committed to.
  <br>*string*, default `"k8s-rendered"`
<a id="overrides"></a>
- **`overrides`**: Your changes to nixlab's own apps and nodes, over nixlab's values: overrides.&lt;app&gt;.values (its Helm values), overrides.&lt;app&gt;.releases.&lt;release&gt;, overrides.nixos (every node's NixOS settings). Docs: Configuration, Changing nixlab's apps.
  <br>*attribute set of anything*, default `{ }`

<a id="kubernetes"></a>
## `kubernetes`

Kubernetes (k3s) on the nodes. Off: every app runs natively, behind a gateway on the master (docs: Without Kubernetes).

<a id="kubernetes.enable"></a>
- **`kubernetes.enable`**: Run k3s and the platform's Kubernetes layers.
  <br>*boolean*, default `true`
<a id="kubernetes.external"></a>
- **`kubernetes.external`**: nixlab's apps on your own Kubernetes cluster.
<a id="kubernetes.external.enable"></a>
- **`kubernetes.external.enable`**: nixlab's apps on a Kubernetes cluster that's yours: nixlab renders them (nixlab render, and CI to the rendered branch) for your Argo CD or Flux, and installs nothing else - no k3s, no machines (nodes stays empty), none of its own core. What needs nixlab's own cluster is refused (docs: Running nixlab's apps on your own cluster).
  <br>*boolean*, default `false`
<a id="kubernetes.external.gateways"></a>
- **`kubernetes.external.gateways`**: Your Gateway API gateways, by exposure level ("lan", "public"): an app's route attaches to the one for its level. A level without one is refused for every app that has it.
  <br>*attribute set of (submodule)*, default `{ }`
<a id="kubernetes.external.gateways.<name>.name"></a>
- **`kubernetes.external.gateways.<name>.name`**: The Gateway's name.
  <br>*string*
<a id="kubernetes.external.gateways.<name>.namespace"></a>
- **`kubernetes.external.gateways.<name>.namespace`**: The Gateway's namespace.
  <br>*string*
<a id="kubernetes.external.gateways.<name>.podNamespace"></a>
- **`kubernetes.external.gateways.<name>.podNamespace`**: Where the gateway's own pods run, which each app's NetworkPolicies let in (networkPolicies.enable). Null: the Gateway's namespace.
  <br>*null or string*, default `null`
<a id="kubernetes.external.gateways.<name>.sectionName"></a>
- **`kubernetes.external.gateways.<name>.sectionName`**: The Gateway's listener the routes attach to (null: any listener that takes them).
  <br>*null or string*, default `null`
<a id="kubernetes.external.gitops"></a>
- **`kubernetes.external.gitops`**: Your GitOps controller, which syncs the rendered branch: "argocd" (apply apps/, the app-of-apps, once) or "flux" (apply flux-apps/ once).
  <br>*one of "argocd", "flux"*, default `"argocd"`
<a id="kubernetes.external.namespaceLabels"></a>
- **`kubernetes.external.namespaceLabels`**: Labels on every namespace the apps get (your cluster's own conventions).
  <br>*attribute set of string*, default `{ }`
<a id="kubernetes.external.sops"></a>
- **`kubernetes.external.sops`**: Your GitOps controller decrypts SOPS-encrypted Secrets, so apps with Secrets can run: Flux with a Secret sops-age in flux-system holding your age key; Argo CD with KSOPS as a config management plugin named ksops (nixlab's own Argo CD has both).
  <br>*boolean*, default `false`
<a id="kubernetes.external.storageClass"></a>
- **`kubernetes.external.storageClass`**: The storage class every volume is on (kubectl get storageclass). Needed.
  <br>*null or string*, default `null`
<a id="kubernetes.retire"></a>
- **`kubernetes.retire`**: Shrinking a cluster to one machine (docs/adding-nodes.md): with kubernetes.enable = false and one node, the lab carries its last cluster step (k3s on, the apps handed back natively), which the machine runs while its k3s still holds the cluster, then turns Kubernetes off by itself. nixlab shrink sets it; remove it once nixlab status says the shrink finished (nixlab doctor --fix does).
  <br>*boolean*, default `false`
<a id="kubernetes.runsApps"></a>
- **`kubernetes.runsApps`**: Apps without a runtime of their own run on Kubernetes when they can. Off: natively (on their node, by default the first master), Kubernetes still on, each app's data handed over through its per-app backups: what a lab shrinking to one machine runs by itself on its way (docs/adding-nodes.md), and the first step of turning Kubernetes off on one machine.
  <br>*boolean*, default `true`


<a id="gateway"></a>
## `gateway`

The gateway: Traefik or Cilium's gateway on Kubernetes (HTTPRoutes), Caddy natively (ingress.enable turns the Kubernetes one on; gateway.node and gateway.address place it, whichever it is). More in the [guide](../without-kubernetes.md#placing-the-core-services).

<a id="gateway.address"></a>
- **`gateway.address`**: The gateway's address (from the MetalLB pool): every app's HTTPS.
  <br>*null or IPv4 address (like 192.168.1.10)*, default `null`
<a id="gateway.implementation"></a>
- **`gateway.implementation`**: What serves the Gateway API: Traefik, or Cilium's own gateway (needs network.stack = "cilium"; not with the edge proxy). See modules/core/gateway/dispatcher.nix.
  <br>*one of "cilium", "traefik"*, default `"traefik"`
<a id="gateway.node"></a>
- **`gateway.node`**: Without Kubernetes: the node that runs the gateway (Caddy, with the status page, DDNS and the tunnel's client), by its key in nodes or its hostname (default: the first master). Your router forwards 80 and 443 to it: a node set here needs its fixed address (nodes.&lt;name&gt;.address). Ignored with Kubernetes (k3s schedules it), with a warning.
  <br>*null or string*, default `the first master (by hostname)`


<a id="gitops"></a>
## `gitops`

How the manifests reach the cluster. More in the [guide](../architecture.md#kubernetes-deployment-gitops).

<a id="gitops.enable"></a>
- **`gitops.enable`**: A GitOps controller deploys from the rendered branch. Off: k3s applies nixlab's manifests itself.
  <br>*boolean*, default `profile != "single" && kubernetes.enable && !kubernetes.external.enable`
<a id="gitops.engine"></a>
- **`gitops.engine`**: The GitOps controller: Argo CD (with its web UI) or Flux (lighter, no UI).
  <br>*one of "argocd", "flux"*, default `"argocd"`
<a id="gitops.ui"></a>
- **`gitops.ui`**: Argo CD's web UI at https://argocd.&lt;domain&gt; (on Kubernetes; docs: Services, "The platform's web UIs").
<a id="gitops.ui.enable"></a>
- **`gitops.ui.enable`**: Route it.
  <br>*boolean*, default `true`
<a id="gitops.ui.exposure"></a>
- **`gitops.ui.exposure`**: Who can reach it: "lan" (your LAN and the VPN), "vpn" (only VPN users), "public" (anyone) or "none" (no route). Default: "lan" (it has its own login); with the tunnel or Cilium's gateway without lanGatewayIp, "vpn" for the admin group ("none" without the VPN).
  <br>*null or one of "public", "lan", "vpn", "none"*, default `null`
<a id="gitops.ui.vpnGroups"></a>
- **`gitops.ui.vpnGroups`**: With exposure = "vpn": only these VPN groups' users get in. Default: [ "admin" ].
  <br>*null or (list of string)*, default `null`


<a id="gitServer"></a>
## `gitServer`

The lab's own git server: this repository hosted on one of its nodes, in a Forgejo of its own (not apps.forgejo), no account anywhere (docs: Without GitHub). More in the [guide](../without-github.md).

<a id="gitServer.check"></a>
- **`gitServer.check`**: The check every push to main goes through on the node (Forgejo Actions, at the lowest CPU and disk priority; docs: Without GitHub).
<a id="gitServer.check.memoryMax"></a>
- **`gitServer.check.memoryMax`**: The most memory the runner (and so the check) may use on the node (systemd's MemoryMax): beyond it the check fails, the node's apps don't.
  <br>*string*, default `"3G"`
<a id="gitServer.check.timeoutMinutes"></a>
- **`gitServer.check.timeoutMinutes`**: How long a push's check (the render and every node's evaluation) may take before it fails.
  <br>*positive integer, meaning &gt;0*, default `45`
<a id="gitServer.checkedBranch"></a>
- **`gitServer.checkedBranch`**: The branch the check moves to each commit of main that passed it: what the nodes upgrade from.
  <br>*string*, default `"checked"`
<a id="gitServer.enable"></a>
- **`gitServer.enable`**: Host this repository on a node of the lab, in a Forgejo of the lab's own (a core service: not apps.forgejo, which stays yours for anything else), instead of GitHub or another git server: no account anywhere (docs: Without GitHub). Turn it on and push as usual: at that deploy the node copies the repository from gitRepository (its history, branches and tags) into it; every push to main is then checked there by Forgejo Actions (CI's steps, on the node), and the nodes and Argo CD or Flux follow it only once it passed. The next nixlab command offers to point your origin at it. Off again, the same way back.
  <br>*boolean*, default `false`
<a id="gitServer.exposure"></a>
- **`gitServer.exposure`**: Who reaches it through the gateway, as an app's exposure: "lan" (your LAN and the VPN), "vpn" (only VPN users) or "public".
  <br>*one of "lan", "vpn", "public"*, default `"lan"`
<a id="gitServer.host"></a>
- **`gitServer.host`**: Where you reach it (its web UI, and git over HTTPS), through the gateway.
  <br>*null or string*, default `"git.<domain>"`
<a id="gitServer.name"></a>
- **`gitServer.name`**: The repository's name: &lt;owner&gt;/&lt;name&gt;.
  <br>*string*, default `"lab"`
<a id="gitServer.node"></a>
- **`gitServer.node`**: The node that hosts it (its Forgejo and runner), by its key in nodes or its hostname (default: the first master). It needs its fixed address (nodes.&lt;name&gt;.address): the other nodes and the cluster read the repository there.
  <br>*null or string*, default `the first master (by hostname)`
<a id="gitServer.owner"></a>
- **`gitServer.owner`**: The organization the repository is in (made by itself, owned by its admin, "nixlab", for break-glass only: its password is in the node's /var/lib/nixlab-git/admin-password; the lab's users get accounts of their own, docs: Without GitHub).
  <br>*string*, default `"homelab"`
<a id="gitServer.port"></a>
- **`gitServer.port`**: The nodes' and the cluster's way in, on its node: plain HTTP, from lan.subnet only, and read-only (a proxy in front of Forgejo lets through only git's fetches of the lab's repository: no web UI, no API, no push).
  <br>*16 bit unsigned integer; between 0 and 65535 (both inclusive)*, default `3030`
<a id="gitServer.renovate"></a>
- **`gitServer.renovate`**: Renovate against the lab's git server, on its node, at the lowest CPU and disk priority (docs: Without GitHub).
<a id="gitServer.renovate.enable"></a>
- **`gitServer.renovate.enable`**: Run Renovate on the node, against it: the update pull requests GitHub's Renovate would open (nixlab's preset, your renovate.json5: what merges by itself once its check passes and what waits for you stays the same), opened in it and checked by Forgejo Actions like any push. It needs the internet (the updates' sources); a repository without renovate.json5 is left alone. Docs: Without GitHub.
  <br>*boolean*, default `true`
<a id="gitServer.renovate.memoryMax"></a>
- **`gitServer.renovate.memoryMax`**: The most memory a run may use (systemd's MemoryMax): beyond it the run fails, the node's apps don't.
  <br>*string*, default `"2G"`
<a id="gitServer.renovate.schedule"></a>
- **`gitServer.renovate.schedule`**: When it runs (systemd's OnCalendar; a run missed while the node was off happens at its next boot).
  <br>*string*, default `"*-*-* 03:00:00"`
<a id="gitServer.renovate.timeoutMinutes"></a>
- **`gitServer.renovate.timeoutMinutes`**: How long a run may take before it's stopped (the next one carries on).
  <br>*positive integer, meaning &gt;0*, default `60`
<a id="gitServer.webPort"></a>
- **`gitServer.webPort`**: Its Forgejo itself on its node (the web UI, the API, pushes): the gateway's way in, open to the lab's nodes only (their addresses, nodes.&lt;name&gt;.address), so you reach it through the gateway with its exposure.
  <br>*16 bit unsigned integer; between 0 and 65535 (both inclusive)*, default `3031`


<a id="metallb"></a>
## `metallb`

MetalLB: fixed LAN addresses for services.

<a id="metallb.enable"></a>
- **`metallb.enable`**: Off: k3s' own load balancer (or Cilium's, with network.stack = "cilium"), on the nodes' addresses.
  <br>*boolean*, default `profile != "single" && kubernetes.enable && !kubernetes.external.enable && network.stack != "cilium"`


<a id="storage"></a>
## `storage`

The lab's storage: volumes replicated across nodes (Longhorn), or not.

<a id="storage.enable"></a>
- **`storage.enable`**: Off: k3s' local-path storage (a volume lives on one node).
  <br>*boolean*, default `profile != "single" && kubernetes.enable && !kubernetes.external.enable`
<a id="storage.longhorn"></a>
- **`storage.longhorn`**: Settings only Longhorn itself has.
<a id="storage.longhorn.autoUpdate"></a>
- **`storage.longhorn.autoUpdate`**: With GitOps: the master applies a new Longhorn render (a chart bump, changed settings) by itself, every 10 minutes, but only when it's a safe step: a patch release or exactly one minor version up (never a major change or a downgrade), with every volume healthy or detached and no rebuild or engine upgrade running. Otherwise it holds and says why (the LonghornUpdateHeld alert after a day). Off: Longhorn changes wait for you to sync them (Argo CD's Sync, `flux resume kustomization longhorn`), as before.
  <br>*boolean*, default `true`
<a id="storage.longhorn.ui"></a>
- **`storage.longhorn.ui`**: Longhorn's web UI (volumes and backups: it can delete them) at https://longhorn.&lt;domain&gt; (on Kubernetes; docs: Services, "The platform's web UIs").
<a id="storage.longhorn.ui.enable"></a>
- **`storage.longhorn.ui.enable`**: Route it.
  <br>*boolean*, default `true`
<a id="storage.longhorn.ui.exposure"></a>
- **`storage.longhorn.ui.exposure`**: Who can reach it: "lan" (your LAN and the VPN), "vpn" (only VPN users), "public" (anyone) or "none" (no route). Default: "lan" behind the login with single sign-on (sso.enable, with Traefik), otherwise "vpn" for the admin group ("none" without the VPN). Never "public" without the login: it has no login of its own.
  <br>*null or one of "public", "lan", "vpn", "none"*, default `null`
<a id="storage.longhorn.ui.login"></a>
- **`storage.longhorn.ui.login`**: Behind nixlab's login (with exposure "lan" or "public"): single sign-on through Dex, letting in the admin group's VPN users (they log in over the VPN once; the session then works on your LAN too). Needs sso.enable and Traefik. Default: on when those are.
  <br>*null or boolean*, default `null`
<a id="storage.longhorn.ui.vpnGroups"></a>
- **`storage.longhorn.ui.vpnGroups`**: With exposure = "vpn": only these VPN groups' users get in. Default: [ "admin" ].
  <br>*null or (list of string)*, default `null`


<a id="ingress"></a>
## `ingress`

The gateway (Gateway API): https://&lt;app&gt;.&lt;domain&gt;.

<a id="ingress.enable"></a>
- **`ingress.enable`**: Route apps through the gateway.
  <br>*boolean*, default `kubernetes.enable && !kubernetes.external.enable`


<a id="certManager"></a>
## `certManager`

cert-manager: TLS certificates.

<a id="certManager.caPage"></a>
- **`certManager.caPage`**: With the internal CA (no Cloudflare), on Kubernetes: https://ca.&lt;domain&gt;, the CA's certificate to download (the certificate only, never a key) and how to trust it on your devices. `nixlab ca` fetches it too.
<a id="certManager.caPage.enable"></a>
- **`certManager.caPage.enable`**: Serve the page.
  <br>*boolean*, default `true`
<a id="certManager.caPage.exposure"></a>
- **`certManager.caPage.exposure`**: Who can reach it: "lan", "vpn", "public" or "none". Default: "lan" (with the tunnel or Cilium's gateway without lanGatewayIp, "vpn"; "none" without the VPN).
  <br>*null or one of "public", "lan", "vpn", "none"*, default `null`
<a id="certManager.enable"></a>
- **`certManager.enable`**: Issue certificates (Let's Encrypt with Cloudflare, otherwise an internal CA).
  <br>*boolean*, default `kubernetes.enable && !kubernetes.external.enable`


