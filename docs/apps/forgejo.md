<!-- Generated from catalog/forgejo.nix by catalog/_apps-page.nix: don't edit
     by hand. Regenerate: nix run .#fix -->
<a id="app-forgejo"></a>
# Forgejo

Git hosting (Forgejo), with pull mirrors of other repositories if you list them.

[Homepage](https://forgejo.org). Tier: **popular** ([what that means](../catalog-entries.html#catalog-tiers)).

```nix
apps.forgejo.enable = true;
```

## Getting started

1. `apps.forgejo.enable = true;` brings it up at `https://forgejo.<domain>`.
2. Sign in as its first admin (the lab's `firstAdmin.name`, `nixlab` by default): get its password with `nixlab secrets get forgejo_admin_account_password`. Sign-ups follow the lab's `signups` (`"closed"` by default, or `"open"`: it has no invitations); closed, single sign-on still lets VPN users in.
3. Its email is the lab's `mail` (password resets, notifications), its time zone the lab's `timeZone`: see [Settings for every app](../configuration.md#settings-for-every-app).
4. List repositories to mirror in `apps.forgejo.mirrors`: it creates and keeps them in sync hourly, owned by its first admin.

## Its own settings

| Setting | Type | Default | Description |
|---|---|---|---|
| [`mirrors`](../options/apps.html#apps.forgejo.mirrors) | list of string | `[ ]` | Repositories to keep mirrored, as clone URLs. They're owned by its first admin (firstAdmin, "nixlab" by default), whose password is `nixlab secrets get forgejo_admin_account_password`. |

## Settings every app has

| Setting | Type | Default | Description |
|---|---|---|---|
| [`allowFrom`](../options/apps.html#apps.<name>.allowFrom) | null or (list of string) | `null` | On Kubernetes: the apps (or namespaces) whose pods may connect to this app, besides the gateway, the VPN, the status page and monitoring (apps are isolated from each other: networkPolicies). An unknown name is an error. Default: none. |
| [`auth`](../options/apps.html#apps.<name>.auth) | boolean | `false` | A login page in front of the app (vars.nix auth: only people in auth.allowedEmails get in), on Kubernetes or natively. For apps with a login of their own, and not for apps reached by other clients than a browser (e.g. Forgejo: git over HTTPS couldn't get through). |
| [`calls`](../options/apps.html#apps.<name>.calls) | null or (list of string) | `null` | On Kubernetes: the apps this app connects to; each of them lets it in (as if it named this app in its allowFrom), so the dependency is written once, here. An unknown name is an error. Default: none. |
| [`enable`](../options/apps.html#apps.<name>.enable) | boolean | `false` | Run this catalog app. |
| [`exposure`](../options/apps.html#apps.<name>.exposure) | null or one of "public", "lan", "vpn", "none" | `"lan"` | Who can reach it: "public" (anyone; a public DNS record with Cloudflare), "lan" (your LAN and the VPN, by client address), "vpn" (only VPN users, through the VPN: needs vpn.enable), "none" (no route). Default: the catalog entry's (most are "lan"), or "public" for a host under one of edge.domains. |
| [`firstAdmin.email`](../options/apps.html#apps.<name>.firstAdmin.email) | null or string | `null` | Its email, for an app that has one for it (some sign in with it). Default: each app's own. |
| [`firstAdmin.name`](../options/apps.html#apps.<name>.firstAdmin.name) | null or string | `null` | Its name. Default: each app's own (the catalog page's Lab-wide column). |
| [`fresh`](../options/apps.html#apps.<name>.fresh) | null or boolean | `null` (this app: `false`) | Switching its runtime doesn't carry its data: each side starts with what it has (its data on the other side stays). Needed to switch an entry whose data can't be carried (move.enable = false); quiets the warning for an app without per-app backups. Default: false (with per-app backups to S3, the side it leaves hands its data over and the side it reaches takes it before the app starts: docs, Switching an app between Kubernetes and native). |
| [`handover`](../options/apps.html#apps.<name>.handover) | null or (attribute set of anything) | `null` | What its data needs when its runtime changes, over its entry's (the catalog's catalog/handover/&lt;name&gt;.nix): volumes.&lt;volume&gt;.subPath / owner / exclude ({ native; kubernetes; } for the first two), convert, move = { enable = false; reason; }, a chart's claims.&lt;volume&gt;. Docs: Switching an app between Kubernetes and native. |
| [`host`](../options/apps.html#apps.<name>.host) | null or string | `null` (this app: `"forgejo.<domain>"`) | Where it's reached (default &lt;name&gt;.&lt;domain&gt;). |
| [`isolation`](../options/apps.html#apps.<name>.isolation) | null or boolean | `null` (this app: `true`) | On Kubernetes: false lets every pod in the cluster connect to the app's namespace (no isolation), for an app that something unusual must reach. Default: isolated (networkPolicies.enable). |
| [`keepOldData`](../options/apps.html#apps.<name>.keepOldData) | null or boolean | `null` (this app: `true`) | When its runtime changes, keep the data on the side it left (and, when it comes back, set it aside in .nixlab-retired-&lt;id&gt;/ next to the data it gets). false: the side it left deletes it once the other side has taken it over. Default: true. |
| [`kubernetes`](../options/apps.html#apps.<name>.kubernetes) | attribute set of anything | `{ }` | Your settings for the app's Kubernetes side of its own (the catalog's Runs column), over its entry's: Helm values for a chart; for an image, nixlab.webApp arguments (env, args, resources, ...). Merged, lists replaced. Warned about when it runs natively, or has no Kubernetes side of its own, where it doesn't apply. |
| [`mail.from`](../options/apps.html#apps.<name>.mail.from) | string |  | The address the apps send from. |
| [`mail.host`](../options/apps.html#apps.<name>.mail.host) | string |  | The SMTP server. |
| [`mail.passwordSecret`](../options/apps.html#apps.<name>.mail.passwordSecret) | string | `"mail_password"` | With user: the name of its password among your secrets (`nixlab secrets set mail_password`). Each app taking mail gets it in its own Secret, &lt;app&gt;-mail (key password). |
| [`mail.port`](../options/apps.html#apps.<name>.mail.port) | 16 bit unsigned integer; between 0 and 65535 (both inclusive) | `587` | Its port: 587 (STARTTLS) or 465 (TLS from the first byte). |
| [`mail.user`](../options/apps.html#apps.<name>.mail.user) | null or string | `null` | Its login, when it needs one. Its password is one of your secrets (passwordSecret), never in Nix. |
| [`native`](../options/apps.html#apps.<name>.native) | attribute set of anything | `{ }` | Your NixOS settings for the app, over its entry's native side (e.g. services.vaultwarden.config.SMTP_HOST): when it runs natively, and on Kubernetes in its NixOS image (apps.&lt;name&gt;.nixosImage). Warned about when it runs on a Kubernetes side of its own (a chart or an image), where it doesn't apply. |
| [`node`](../options/apps.html#apps.<name>.node) | null or string | `null` | The node it runs on, by hostname (default: natively, the first master; on Kubernetes, wherever it's scheduled), or a host's (hosts: natively only). |
| [`runtime`](../options/apps.html#apps.<name>.runtime) | null or one of "native", "kubernetes" | `native, kubernetes` | How it runs: "kubernetes" (a pod, with failover and replicated storage) or "native" (its NixOS module on a node). Default: kubernetes when the lab runs k3s (kubernetes.enable), else native. |
| [`signups`](../options/apps.html#apps.<name>.signups) | null or one of "closed", "open", "invite" | `null` | Its own sign-ups, instead of the lab-wide signups: "closed", "open" or "invite", as far as the app has them (the catalog's Lab-wide column). |
| [`sso`](../options/apps.html#apps.<name>.sso) | null or boolean | `null` (this app: `true`) | Single sign-on for the app, for those with an SSO column in the catalog (docs: SSO): its OIDC client registered with the selected provider (sso.provider) and its login set up. Default: on with sso.enable, on Kubernetes. false: off. |
| [`timeZone`](../options/apps.html#apps.<name>.timeZone) | null or time zone (Region/City like "Europe/Berlin", or UTC: timedatectl list-timezones lists them) | `null` | Its own time zone, instead of the lab-wide timeZone. |
| [`vpnGroups`](../options/apps.html#apps.<name>.vpnGroups) | null or (list of string) | `null` | With exposure = "vpn": only the users of these VPN groups (users.&lt;name&gt;.vpn.&lt;device&gt;.group) get in, everyone else gets 403. Default: every VPN user. |

## Its data

| Volume | Size | Backed up |
|---|---|---|
| `var-lib-forgejo` | `10Gi` | yes |

## Moving your data in

nixlab recognizes these images' own layout:

| Image | Volume | Path |
|---|---|---|
| `code.forgejo.org/forgejo/forgejo` | `var-lib-forgejo` | `/data` |

Its database is a SQLite file in that volume: carried with it, no separate step.
