# Built-in apps

The apps nixlab ships, and the App Catalog's (apps.&lt;name&gt;.enable). Your own go in apps/ (see Adding Apps). All of these go in `vars.nix`.

<!-- Generated from modules/vars/options.nix (nix build .#options-doc): don't edit by hand. -->

<a id="signups"></a>
- **`signups`**: Whether people can make their own account in the apps: "closed" (the default: an admin makes them, or single sign-on does), "open" (anyone reaching the app), or "invite" (only invited people: for the apps that have invitations). apps.&lt;name&gt;.signups for one app.
  <br>*one of "closed", "open", "invite"*, default `"closed"`

<a id="apps"></a>
## `apps`

Apps from nixlab's catalog (docs: App Catalog), each on with apps.&lt;name&gt;.enable = true.

<a id="apps.<name>.allowFrom"></a>
- **`apps.<name>.allowFrom`**: On Kubernetes: the apps (or namespaces) whose pods may connect to this app, besides the gateway, the VPN, the status page and monitoring (apps are isolated from each other: networkPolicies). An unknown name is an error. Default: none.
  <br>*null or (list of string)*, default `null`
<a id="apps.<name>.auth"></a>
- **`apps.<name>.auth`**: A login page in front of the app (vars.nix auth: only people in auth.allowedEmails get in), on Kubernetes or natively. For apps with a login of their own, and not for apps reached by other clients than a browser (e.g. Forgejo: git over HTTPS couldn't get through).
  <br>*boolean*, default `false`
<a id="apps.<name>.calls"></a>
- **`apps.<name>.calls`**: On Kubernetes: the apps this app connects to; each of them lets it in (as if it named this app in its allowFrom), so the dependency is written once, here. An unknown name is an error. Default: none.
  <br>*null or (list of string)*, default `null`
<a id="apps.<name>.enable"></a>
- **`apps.<name>.enable`**: Run this catalog app.
  <br>*boolean*, default `false`
<a id="apps.<name>.exposure"></a>
- **`apps.<name>.exposure`**: Who can reach it: "public" (anyone; a public DNS record with Cloudflare), "lan" (your LAN and the VPN, by client address), "vpn" (only VPN users, through the VPN: needs vpn.enable), "none" (no route). Default: the catalog entry's (most are "lan"), or "public" for a host under one of edge.domains.
  <br>*null or one of "public", "lan", "vpn", "none"*, default `null`
<a id="apps.<name>.firstAdmin"></a>
- **`apps.<name>.firstAdmin`**: Its own first admin account's name or email, over the lab-wide firstAdmin. Only at its first start: renaming it later doesn't rename an account the app made already.
<a id="apps.<name>.firstAdmin.email"></a>
- **`apps.<name>.firstAdmin.email`**: Its email, for an app that has one for it (some sign in with it). Default: each app's own.
  <br>*null or string*, default `null`
<a id="apps.<name>.firstAdmin.name"></a>
- **`apps.<name>.firstAdmin.name`**: Its name. Default: each app's own (the catalog page's Lab-wide column).
  <br>*null or string*, default `null`
<a id="apps.<name>.fresh"></a>
- **`apps.<name>.fresh`**: Switching its runtime doesn't carry its data: each side starts with what it has (its data on the other side stays). Needed to switch an entry whose data can't be carried (move.enable = false); quiets the warning for an app without per-app backups. Default: false (with per-app backups to S3, the side it leaves hands its data over and the side it reaches takes it before the app starts: docs, Switching an app between Kubernetes and native).
  <br>*null or boolean*, default `null`
<a id="apps.<name>.handover"></a>
- **`apps.<name>.handover`**: What its data needs when its runtime changes, over its entry's (the catalog's catalog/handover/&lt;name&gt;.nix): volumes.&lt;volume&gt;.subPath / owner / exclude ({ native; kubernetes; } for the first two), convert, move = { enable = false; reason; }, a chart's claims.&lt;volume&gt;. Docs: Switching an app between Kubernetes and native.
  <br>*null or (attribute set of anything)*, default `null`
<a id="apps.<name>.host"></a>
- **`apps.<name>.host`**: Where it's reached (default &lt;name&gt;.&lt;domain&gt;).
  <br>*null or string*, default `null`
<a id="apps.<name>.isolation"></a>
- **`apps.<name>.isolation`**: On Kubernetes: false lets every pod in the cluster connect to the app's namespace (no isolation), for an app that something unusual must reach. Default: isolated (networkPolicies.enable).
  <br>*null or boolean*, default `null`
<a id="apps.<name>.keepOldData"></a>
- **`apps.<name>.keepOldData`**: When its runtime changes, keep the data on the side it left (and, when it comes back, set it aside in .nixlab-retired-&lt;id&gt;/ next to the data it gets). false: the side it left deletes it once the other side has taken it over. Default: true.
  <br>*null or boolean*, default `null`
<a id="apps.<name>.kubernetes"></a>
- **`apps.<name>.kubernetes`**: Your settings for the app's Kubernetes side of its own (the catalog's Runs column), over its entry's: Helm values for a chart; for an image, nixlab.webApp arguments (env, args, resources, ...). Merged, lists replaced. Warned about when it runs natively, or has no Kubernetes side of its own, where it doesn't apply.
  <br>*attribute set of anything*, default `{ }`
<a id="apps.<name>.mail"></a>
- **`apps.<name>.mail`**: Its own SMTP account, instead of the lab-wide mail (same fields). For an app with mail in the catalog's Lab-wide column.
<a id="apps.<name>.mail.from"></a>
- **`apps.<name>.mail.from`**: The address the apps send from.
  <br>*string*
<a id="apps.<name>.mail.host"></a>
- **`apps.<name>.mail.host`**: The SMTP server.
  <br>*string*
<a id="apps.<name>.mail.passwordSecret"></a>
- **`apps.<name>.mail.passwordSecret`**: With user: the name of its password among your secrets (`nixlab secrets set mail_password`). Each app taking mail gets it in its own Secret, &lt;app&gt;-mail (key password).
  <br>*string*, default `"mail_password"`
<a id="apps.<name>.mail.port"></a>
- **`apps.<name>.mail.port`**: Its port: 587 (STARTTLS) or 465 (TLS from the first byte).
  <br>*16 bit unsigned integer; between 0 and 65535 (both inclusive)*, default `587`
<a id="apps.<name>.mail.user"></a>
- **`apps.<name>.mail.user`**: Its login, when it needs one. Its password is one of your secrets (passwordSecret), never in Nix.
  <br>*null or string*, default `null`
<a id="apps.<name>.native"></a>
- **`apps.<name>.native`**: Your NixOS settings for the app, over its entry's native side (e.g. services.vaultwarden.config.SMTP_HOST): when it runs natively, and on Kubernetes in its NixOS image (apps.&lt;name&gt;.nixosImage). Warned about when it runs on a Kubernetes side of its own (a chart or an image), where it doesn't apply.
  <br>*attribute set of anything*, default `{ }`
<a id="apps.<name>.nixosImage"></a>
- **`apps.<name>.nixosImage`**: For an app without a Kubernetes deployment of its own (no chart or image: the catalog's Runs column says "NixOS image"): allow it on Kubernetes as a NixOS image, its NixOS configuration booted under systemd in a pod (built on your nodes, its data at the same paths as natively). Without it such an app can't run on Kubernetes: set runtime = "native", or this. Ignored (warned about) for an app with a Kubernetes side of its own.
  <br>*boolean*, default `false`
<a id="apps.<name>.node"></a>
- **`apps.<name>.node`**: The node it runs on, by hostname (default: natively, the first master; on Kubernetes, wherever it's scheduled), or a host's (hosts: natively only).
  <br>*null or string*, default `null`
<a id="apps.<name>.runtime"></a>
- **`apps.<name>.runtime`**: How it runs: "kubernetes" (a pod, with failover and replicated storage) or "native" (its NixOS module on a node). Default: kubernetes when the lab runs k3s (kubernetes.enable), else native.
  <br>*null or one of "native", "kubernetes"*, default `null`
<a id="apps.<name>.signups"></a>
- **`apps.<name>.signups`**: Its own sign-ups, instead of the lab-wide signups: "closed", "open" or "invite", as far as the app has them (the catalog's Lab-wide column).
  <br>*null or one of "closed", "open", "invite"*, default `null`
<a id="apps.<name>.sso"></a>
- **`apps.<name>.sso`**: Single sign-on for the app, for those with an SSO column in the catalog (docs: SSO): its OIDC client registered with the selected provider (sso.provider) and its login set up. Default: on with sso.enable, on Kubernetes. false: off.
  <br>*null or boolean*, default `null`
<a id="apps.<name>.timeZone"></a>
- **`apps.<name>.timeZone`**: Its own time zone, instead of the lab-wide timeZone.
  <br>*null or time zone (Region/City like "Europe/Berlin", or UTC: timedatectl list-timezones lists them)*, default `null`
<a id="apps.<name>.users"></a>
- **`apps.<name>.users`**: Which of the lab's users (users.&lt;name&gt;) get an account in it, for an app that makes them (the catalog's Lab-wide column: users). Default: all of them. One left out (or removed) has theirs disabled, never deleted.
  <br>*null or (list of string)*, default `null`
<a id="apps.<name>.vpnGroups"></a>
- **`apps.<name>.vpnGroups`**: With exposure = "vpn": only the users of these VPN groups (users.&lt;name&gt;.vpn.&lt;device&gt;.group) get in, everyone else gets 403. Default: every VPN user.
  <br>*null or (list of string)*, default `null`
<a id="apps.audiobookshelf"></a>
- **`apps.audiobookshelf`**: audiobookshelf from the catalog: its own settings.
<a id="apps.forgejo"></a>
- **`apps.forgejo`**: forgejo from the catalog: its own settings.
<a id="apps.forgejo.mirrors"></a>
- **`apps.forgejo.mirrors`**: Repositories to keep mirrored, as clone URLs. They're owned by its first admin (firstAdmin, "nixlab" by default), whose password is `nixlab secrets get forgejo_admin_account_password`.
  <br>*list of string*, default `[ ]`
<a id="apps.home-assistant"></a>
- **`apps.home-assistant`**: home-assistant from the catalog: its own settings.
<a id="apps.immich"></a>
- **`apps.immich`**: immich from the catalog: its own settings.
<a id="apps.immich.kubernetesSide"></a>
- **`apps.immich.kubernetesSide`**: Its Kubernetes side, when it runs there: the default, "nixosImage" (its NixOS configuration, as every entry without a Kubernetes side of its own), or "chart" (the official immich-app/immich-charts chart, opt-in: its database can't be carried to or from native yet, docs/catalog-entries.md). Changing this setting while Immich runs on Kubernetes isn't a runtime switch: go through native.
  <br>*one of "nixosImage", "chart"*, default `"nixosImage"`
<a id="apps.immich.librarySize"></a>
- **`apps.immich.librarySize`**: The size of its library (photos and videos) on Kubernetes.
  <br>*string*, default `"100Gi"`
<a id="apps.jellyfin"></a>
- **`apps.jellyfin`**: jellyfin from the catalog: its own settings.
<a id="apps.navidrome"></a>
- **`apps.navidrome`**: navidrome from the catalog: its own settings.
<a id="apps.nextcloud"></a>
- **`apps.nextcloud`**: nextcloud from the catalog: its own settings.
<a id="apps.nextcloud.dataSize"></a>
- **`apps.nextcloud.dataSize`**: The size of its files' volume on Kubernetes.
  <br>*string*, default `"50Gi"`
<a id="apps.nextcloud.kubernetesSide"></a>
- **`apps.nextcloud.kubernetesSide`**: Its Kubernetes side, when it runs there: the default, "nixosImage" (its NixOS configuration, as every entry without a Kubernetes side of its own), or "chart" (the official nextcloud/helm chart, opt-in: not proven enough yet to be the default). A runtime switch between the native side and the chart carries its data: its files converted between the two layouts, its database as a dump (docs/nextcloud.md). Changing this setting while Nextcloud runs on Kubernetes isn't a runtime switch: go through native.
  <br>*one of "nixosImage", "chart"*, default `"nixosImage"`
<a id="apps.signal-proxy"></a>
- **`apps.signal-proxy`**: signal-proxy from the catalog: its own settings.
<a id="apps.telegram-proxy"></a>
- **`apps.telegram-proxy`**: telegram-proxy from the catalog: its own settings.
<a id="apps.umami"></a>
- **`apps.umami`**: umami from the catalog: its own settings.
<a id="apps.uptime-kuma"></a>
- **`apps.uptime-kuma`**: uptime-kuma from the catalog: its own settings.
<a id="apps.vaultwarden"></a>
- **`apps.vaultwarden`**: vaultwarden from the catalog: its own settings.


<a id="mail"></a>
## `mail`

The SMTP account every app that sends email uses (password reset, invitations, notifications): host, port, from, and user (its password: `nixlab secrets set mail_password`). apps.&lt;name&gt;.mail for one of its own. Null: none. More in the [guide](../configuration.md#settings-for-every-app).

<a id="mail.from"></a>
- **`mail.from`**: The address the apps send from.
  <br>*string*
<a id="mail.host"></a>
- **`mail.host`**: The SMTP server.
  <br>*string*
<a id="mail.passwordSecret"></a>
- **`mail.passwordSecret`**: With user: the name of its password among your secrets (`nixlab secrets set mail_password`). Each app taking mail gets it in its own Secret, &lt;app&gt;-mail (key password).
  <br>*string*, default `"mail_password"`
<a id="mail.port"></a>
- **`mail.port`**: Its port: 587 (STARTTLS) or 465 (TLS from the first byte).
  <br>*16 bit unsigned integer; between 0 and 65535 (both inclusive)*, default `587`
<a id="mail.user"></a>
- **`mail.user`**: Its login, when it needs one. Its password is one of your secrets (passwordSecret), never in Nix.
  <br>*null or string*, default `null`


<a id="firstAdmin"></a>
## `firstAdmin`

The admin account an app makes at its first start (for the apps that have one), its password generated: `nixlab secrets get &lt;app&gt;_admin_account_password`. apps.&lt;name&gt;.firstAdmin for one app. More in the [guide](../configuration.md#settings-for-every-app).

<a id="firstAdmin.email"></a>
- **`firstAdmin.email`**: Its email, for an app that has one for it (some sign in with it). Default: each app's own.
  <br>*null or string*, default `null`
<a id="firstAdmin.name"></a>
- **`firstAdmin.name`**: Its name. Default: each app's own (the catalog page's Lab-wide column).
  <br>*null or string*, default `null`


<a id="sso"></a>
## `sso`

Single sign-on (OIDC) at https://auth.&lt;domain&gt; (docs: SSO). More in the [guide](../sso.md).

<a id="sso.clients"></a>
- **`sso.clients`**: OIDC clients of your own apps: { id; name ? id; redirectURIs; public ? false; namespace ? id; }. One that isn't public gets a generated secret, in the Secret sso-&lt;id&gt; (key client-secret) in its namespace.
  <br>*list of attribute set of anything*, default `[ ]`
<a id="sso.enable"></a>
- **`sso.enable`**: Run single sign-on.
  <br>*boolean*, default `false`
<a id="sso.provider"></a>
- **`sso.provider`**: Which identity provider: Authelia (the default: your own password and a second factor, MFA and passkeys; Kubernetes or native), Dex (automatic login over the VPN, no password, Kubernetes only) or Kanidm (the same as Authelia's, with passkeys as a credential of their own, every OIDC client public). Switching is config only (docs/choices.md, Login). See modules/core/sso/.
  <br>*one of "authelia", "dex", "kanidm"*, default `"authelia"`
<a id="sso.requireMfa"></a>
- **`sso.requireMfa`**: Kanidm only (sso.provider = "kanidm"): require a second factor (passkey or TOTP), not a password alone, to sign in (its own credential_type_minimum = "mfa"). false relaxes it to a password alone ("any") - the test lab's own relaxation; leave it on for a real lab.
  <br>*boolean*, default `true`


<a id="statusPage"></a>
## `statusPage`

A status page at status.&lt;domain&gt;: a monitor per app, made from your apps (docs: Adding Apps).

<a id="statusPage.enable"></a>
- **`statusPage.enable`**: Run the status page (Gatus).
  <br>*boolean*, default `false`
<a id="statusPage.exposure"></a>
- **`statusPage.exposure`**: Who can reach it: "lan" (your LAN and the VPN), "public" (anyone), "vpn" (only VPN users) or "none" (no route).
  <br>*one of "public", "lan", "vpn", "none"*, default `"lan"`


<a id="auth"></a>
## `auth`

Logging in to apps with auth = true, at https://login.&lt;domain&gt; (docs: Adding Apps).

<a id="auth.allowedEmails"></a>
- **`auth.allowedEmails`**: Who may get in, by the email their provider vouches for.
  <br>*list of string*, default `[ ]`
<a id="auth.oidcIssuer"></a>
- **`auth.oidcIssuer`**: provider = "oidc": the provider's issuer URL.
  <br>*string*, default `""`
<a id="auth.provider"></a>
- **`auth.provider`**: Who people log in with.
  <br>*one of "github", "google", "oidc"*, default `"github"`


