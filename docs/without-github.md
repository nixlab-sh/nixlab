# Without GitHub

By default your lab's repository lives on GitHub: its CI checks every push and renders the Kubernetes manifests, Renovate opens update pull requests, and the [nodes](./glossary.md#node), Argo CD or Flux read it from there. None of that needs an account if you'd rather not have one. One setting moves it onto the lab itself:

```nix
# vars.nix
gitServer.enable = true;
```

Commit and push it as usual. At that deploy, one of your nodes (the first master, unless `gitServer.node` says otherwise) starts **the lab's git server**: a Forgejo of the lab's own, with a web UI at `https://git.<domain>` (`gitServer.host`, reached through the gateway like an app, `lan` by default: `gitServer.exposure`). It copies the repository from `gitRepository` by itself, with its history, its branches (the rendered one included) and its tags. Until it can reach `gitRepository`, it tries again every 30 seconds. From then on the nodes and Argo CD or Flux read that copy, the repository never leaves your network, and every push to it is checked on the node.

Your own clone's `origin` is the one thing a deploy can't change. The next `nixlab` command you run notices and offers to point it at the lab, keeping the old one as `previous`, and pushes anything the lab doesn't have yet. `nixlab remote` does the same on its own (`--yes` doesn't ask). Pushing there asks for a login: your own (see [Who signs in](#who-signs-in)).

**Turning it off** works the same way back: set `gitServer.enable = false;` and commit. The next `nixlab` command pushes that commit to `gitRepository` first, then to the lab, and points `origin` back. The lab's check won't let the nodes follow a commit that turns it off before `gitRepository` has it, because the nodes read `gitRepository` again once they deploy it. The lab's git server's data stays on the node (`/var/lib/nixlab-git`), unused, until you delete it.

A lab that never had a repository anywhere else (`nixlab start` or `nixlab keep`, answering `lab` where it asks where your repo lives) starts with an empty one and no `gitRepository` at all.

## Who signs in

Each of the lab's [users](./people.md) (`users.<name>`) gets an account in it, named after them, the way apps without single sign-on make theirs:

- **Admins** (`admin = true`) are Forgejo admins: they push to the repository and see everything. Other users get an account that reads it.
- **Their first password** is generated into your secrets: `nixlab secrets get nixlab_git_user_<name>_password` (a `-` in the name is a `_`). Push over HTTPS with your name and that password, and let git's credential helper remember it. You can change it in the web UI afterwards; nixlab never touches it again.
- **Removing a user** disables their account, never deletes it: their name and anything they made stay, and declaring them again turns it back on.
- **With [single sign-on](./sso.md)** (`sso.enable`, with a provider that runs on the node: a lab without Kubernetes, Authelia or Kanidm), the login page also offers the lab's provider, and the first sign-in through it links to their account by name. Git over HTTPS still takes the password above (or a token made in the web UI): git can't go through a browser login.

Users don't carry SSH keys in `vars.nix`, and the lab's git server has no SSH (one port fewer to route and open): pushing is over HTTPS only.

Its admin, `nixlab`, isn't anyone's account: it owns the repository and is there for break-glass only, when nobody else can sign in. Its password is on the node: `sudo cat /var/lib/nixlab-git/admin-password`.

## The lab's git server is not the catalog's Forgejo

They're two different things:

- **The lab's git server** (`gitServer.*`) is a core service, like the gateway or DNS. It holds one repository, your lab's own, and exists so the lab doesn't need GitHub. It has its own user, data (`/var/lib/nixlab-git`), database, ports (`gitServer.port`, 3030, and `gitServer.webPort`, 3031), address (`git.<domain>`), admin and backup.
- **Forgejo from the [App Catalog](./catalog.md)** (`apps.forgejo`) is an app like any other: your general-purpose git hosting, for whatever you like, at `https://forgejo.<domain>`.

They share nothing but the Forgejo program itself. You can run either one, or both on the same machine, and changing one never touches the other. nixlab refuses a setup where the two would collide on an address or a port.

## How a push gets to your nodes

1. **You push** to `main`, over HTTPS. The push is taken right away: the check doesn't run inside `git push`.
2. **Forgejo Actions checks it** on the node: a runner there, using the node's own Nix, runs the same steps as CI on GitHub. That is the leak guard (no secret in plain text), the [generated Secrets](./secrets.md), every node's configuration evaluated, and the Kubernetes manifests rendered. You see the run and its log in the web UI, next to the commit.
3. **Only if it passes:**
    - the Secrets it generated are committed on top of your push (`git pull` gets them, as with CI's commit on GitHub);
    - the rendered manifests are committed to `renderedBranch`, which Argo CD or Flux syncs;
    - the branch the nodes upgrade from, `gitServer.checkedBranch` (`checked`), moves to it: a commit on top of yours, with the same files, signed with your cluster SSH key (the private half the nodes already have, `private_ssh_key` in `secrets.yaml`). The nightly upgrade (or continuous deploys with comin, see [Updates](./updates.md)) builds from there, and only once that signature checks out against `clusterSshKey` in `vars.nix`.

   A commit that fails leaves all three where they were: the nodes and the cluster stay on the last good commit until you push a fix.

The workflow that runs the check (`.forgejo/workflows/nixlab.yml`) is nixlab's: the lab's git server puts it in the repository, and puts it back if it's changed. Forgejo then ignores the repository's `.github/workflows/`.

The nodes and Argo CD or Flux read the repository over plain HTTP at `http://<node address>:3030/homelab/lab.git` (`gitServer.port`, `gitServer.owner`, `gitServer.name`), open to `lan.subnet` only. That port is read-only: a proxy in front of Forgejo lets through only git's fetches of the lab's repository, and refuses the web UI, the API, logins and pushes, so no password or token crosses your LAN in clear text there. Forgejo itself listens on `gitServer.webPort` (3031), open only to the lab's nodes (where the gateway runs), and you reach it through the gateway, over HTTPS, with `gitServer.exposure`. The node needs its fixed address (`nodes.<name>.address`); give the other nodes theirs too, or Forgejo's own port stays open to all of `lan.subnet` (with a warning).

Why plain HTTP and not `https://git.<domain>` for them? Their upgrades must work even when the very things HTTPS goes through are what's broken. If a bad change breaks the gateway, the lab's DNS or its certificates, a node reading through them couldn't fetch the fix, and you'd have to repair it by hand. The direct address depends on nothing but the node and your LAN. Without Cloudflare, HTTPS would also mean every node and Argo CD's pods trusting the lab's own CA first. What they read is what GitHub would show them anyway: secrets stay encrypted. Your own browser and `git push` do go through the gateway's HTTPS.

Plain HTTP can be answered by anything on your LAN that gets between a node and the git server's node. That's why the nodes don't trust what it serves: every commit on the checked branch is signed (on the git server's node, by `nixlab-git-sign`, never by the check's runner), and comin, the nightly upgrade and the [Linux hosts](./other-linux-hosts.md)' upgrades build only a commit whose signature matches the cluster key their current system has. The nightly upgrade and the hosts fetch it into a local copy first (`/var/lib/nixlab-upgrade/verified.git`, `/var/lib/nixlab-host/verified.git`) and build from there; anything unsigned is refused and the machine stays where it was. Not covered: Argo CD or Flux syncing the rendered branch, `nixlab deploy-host`'s first build on a host, and `nixlab upgrade` on a node with `autoUpgrade.enable = false` (those fetch the branch directly).

## Resources

The check renders your whole lab and evaluates every node's configuration, like CI does. On the node that takes the memory of a `nix flake check` of your lab: plan on roughly 2 GB free for a small lab, more for many apps or nodes. The runner runs one check at a time, at the lowest CPU and disk priority (`nice 19`, idle I/O) so your apps keep the machine. It is limited to `gitServer.check.memoryMax` (3G) of memory and `gitServer.check.timeoutMinutes` (45) of time; past either, the check fails and the nodes stay where they were. The first check after an update of nixlab or nixpkgs downloads them; later ones reuse what's already in the node's store. Forgejo itself takes a few hundred MB.

On a machine with little memory, give the hosting node swap, point `gitServer.node` at a bigger node, or keep the repository on GitHub.

## What changes

- **CI runs on your node.** The checks run there, after each push, instead of on GitHub's machines.
- **Renovate runs on your node.** See [Updates with Renovate](#updates-with-renovate).
- **Backups.** GitHub was an off-site copy. With [per-app backups](./backups.md) (`backups.apps`) on, the lab's git server is backed up with them, into its own restic repository in the same S3 target, on the same schedule; it stops for the moment it takes (`restic-nixlab-git snapshots` on the node lists them). Every clone of the repository, yours included, is a whole copy too.

## Updates with Renovate

On GitHub, Renovate opens a pull request for each update, CI checks it, and the ones nixlab's preset lets merge by themselves do so once their check passes. With the lab's git server, the same happens on the node (`gitServer.renovate`, on by default):

- **Daily** (`gitServer.renovate.schedule`, 03:00, as on GitHub; a run missed while the node was off happens when it's back), Renovate runs against the lab's git server with your `renovate.json5`, so nixlab's preset decides what it opens, as on GitHub: Helm chart patches and minor versions merge by themselves once their check passes; new major versions, new image tags and digests, and the weekly `flake.lock` update wait for you. A repository without `renovate.json5` is left alone.
- **Its pull requests appear in the web UI**, from its own account, `renovate`. Forgejo Actions checks each of its branches like a push to `main`, after first committing what follows from the pins (`nix run .#fix`, what `renovate-fix.yml` does on GitHub). Nothing from a branch is rendered or deployed; only merging into `main` does that, through the usual check.
- **Merging by itself** happens at Renovate's next run once the branch's check passed (Renovate reads the check's status itself).
- **Its token** is made for each run from its account's password, which is generated into your secrets like the others (`nixlab_git_renovate_password`), never in the repository.
- **Resources:** one run at a time, at the lowest CPU and disk priority, limited to `gitServer.renovate.memoryMax` (2G) and `gitServer.renovate.timeoutMinutes` (60).
- **It needs the internet**, as on GitHub: the updates come from the charts', images' and releases' own sites, and nixlab's preset from GitHub (read anonymously: no account).

Turn it off with `gitServer.renovate.enable = false;` and update with [`nixlab update`](./updates.md) by hand instead.

## What you get now, compared with GitHub

| | On GitHub | On the lab's git server |
| --- | --- | --- |
| Hosting | GitHub, with an account | Your node, no account anywhere |
| Logins | GitHub accounts | The lab's users (admins push), with single sign-on where the provider runs natively |
| Pushing | HTTPS or SSH | HTTPS only |
| Checks of each push | GitHub Actions | Forgejo Actions on the node, the same steps |
| Rendered manifests | CI's commit to `renderedBranch` | The same, from the node's check |
| Update pull requests | Renovate (needs a token you make) | Renovate on the node (its token made for you) |
| Branch rules, reviews | GitHub's | Forgejo's own, if you set them in its web UI |
| Off-site copy | GitHub itself | Per-app backups to S3 (`backups.apps`), and every clone |
