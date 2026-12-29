# Without GitHub

By default your lab's repository lives on GitHub: its CI checks every push and renders the Kubernetes manifests, Renovate opens update pull requests, and the [nodes](./glossary.md#node), Argo CD or Flux read it from there. None of that needs an account if you'd rather not have one. One setting moves it onto the lab itself:

```nix
# vars.nix
gitServer.enable = true;
```

Commit and push it as usual. At that deploy, one of your nodes (the first master, unless `gitServer.node` says otherwise) starts **the lab's git server**: a Forgejo of the lab's own, with a web UI at `https://git.<domain>` (`gitServer.host`, reached through the gateway like an app, `lan` by default: `gitServer.exposure`). It copies the repository from `gitRepository` by itself, with its history, its branches (the rendered one included) and its tags. Until it can reach `gitRepository`, it tries again every 30 seconds. From then on the nodes and Argo CD or Flux read that copy, the repository never leaves your network, and every push to it is checked on the node.

Your own clone's `origin` is the one thing a deploy can't change. The next `nixlab` command you run notices and offers to point it at the lab, keeping the old one as `previous`, and pushes anything the lab doesn't have yet. `nixlab remote` does the same on its own (`--yes` doesn't ask). Pushing there asks for a login: the admin, `nixlab`, whose password is on the node (`sudo cat /var/lib/nixlab-git/admin-password`; let git's credential helper remember it), or an account you make for yourself in its web UI. Accounts made from the lab's users (`users.<name>`, admins from `admin = true`) and single sign-on are coming next, as for other apps.

**Turning it off** works the same way back: set `gitServer.enable = false;` and commit. The next `nixlab` command pushes that commit to `gitRepository` first, then to the lab, and points `origin` back. The lab's check won't let the nodes follow a commit that turns it off before `gitRepository` has it, because the nodes read `gitRepository` again once they deploy it. The lab's git server's data stays on the node (`/var/lib/nixlab-git`), unused, until you delete it.

A lab that never had a repository anywhere else (`nixlab start` or `nixlab keep`, answering `lab` where it asks where your repo lives) starts with an empty one and no `gitRepository` at all.

## The lab's git server is not the catalog's Forgejo

They're two different things:

- **The lab's git server** (`gitServer.*`) is a core service, like the gateway or DNS. It holds one repository, your lab's own, and exists so the lab doesn't need GitHub. It has its own user, data (`/var/lib/nixlab-git`), database, port (`gitServer.port`, 3030), address (`git.<domain>`), admin and backup.
- **Forgejo from the [App Catalog](./catalog.md)** (`apps.forgejo`) is an app like any other: your general-purpose git hosting, for whatever you like, at `https://forgejo.<domain>`.

They share nothing but the Forgejo program itself. You can run either one, or both on the same machine, and changing one never touches the other. nixlab refuses a setup where the two would collide on an address or a port.

## How a push gets to your nodes

1. **You push** to `main`, over HTTPS. The push is taken right away: the check doesn't run inside `git push`.
2. **Forgejo Actions checks it** on the node: a runner there, using the node's own Nix, runs the same steps as CI on GitHub. That is the leak guard (no secret in plain text), the [generated Secrets](./secrets.md), every node's configuration evaluated, and the Kubernetes manifests rendered. You see the run and its log in the web UI, next to the commit.
3. **Only if it passes:**
    - the Secrets it generated are committed on top of your push (`git pull` gets them, as with CI's commit on GitHub);
    - the rendered manifests are committed to `renderedBranch`, which Argo CD or Flux syncs;
    - the branch the nodes upgrade from, `gitServer.checkedBranch` (`checked`), moves to that commit. The nightly upgrade (or continuous deploys with comin, see [Updates](./updates.md)) builds from there.

   A commit that fails leaves all three where they were: the nodes and the cluster stay on the last good commit until you push a fix.

The workflow that runs the check (`.forgejo/workflows/nixlab.yml`) is nixlab's: the lab's git server puts it in the repository, and puts it back if it's changed. Forgejo then ignores the repository's `.github/workflows/`.

The nodes and Argo CD or Flux read the repository over plain HTTP, read-only, at `http://<node address>:3030/homelab/lab.git` (`gitServer.owner`, `gitServer.name`), open to `lan.subnet` only. The node needs its fixed address (`nodes.<name>.address`).

Why plain HTTP and not `https://git.<domain>` for them? Their upgrades must work even when the very things HTTPS goes through are what's broken. If a bad change breaks the gateway, the lab's DNS or its certificates, a node reading through them couldn't fetch the fix, and you'd have to repair it by hand. The direct address depends on nothing but the node and your LAN. Without Cloudflare, HTTPS would also mean every node and Argo CD's pods trusting the lab's own CA first. What they read is what GitHub would show them anyway: secrets stay encrypted. Your own browser and `git push` do go through the gateway's HTTPS.

## Resources

The check renders your whole lab and evaluates every node's configuration, like CI does. On the node that takes the memory of a `nix flake check` of your lab: plan on roughly 2 GB free for a small lab, more for many apps or nodes. The runner runs one check at a time, at the lowest CPU and disk priority (`nice 19`, idle I/O) so your apps keep the machine. It is limited to `gitServer.check.memoryMax` (3G) of memory and `gitServer.check.timeoutMinutes` (45) of time; past either, the check fails and the nodes stay where they were. The first check after an update of nixlab or nixpkgs downloads them; later ones reuse what's already in the node's store. Forgejo itself takes a few hundred MB.

On a machine with little memory, give the hosting node swap, point `gitServer.node` at a bigger node, or keep the repository on GitHub.

## What changes

- **CI runs on your node.** The checks run there, after each push, instead of on GitHub's machines.
- **No Renovate yet.** Nothing opens update pull requests. Updates come with [`nixlab update`](./updates.md), run by hand: it lists what's out of date and applies one update at a time, each checked, and you push. Renovate against the lab's git server (a scheduled run with nixlab's preset) is the next step.
- **Backups.** GitHub was an off-site copy. With [per-app backups](./backups.md) (`backups.apps`) on, the lab's git server is backed up with them, into its own restic repository in the same S3 target, on the same schedule; it stops for the moment it takes (`restic-nixlab-git snapshots` on the node lists them). Every clone of the repository, yours included, is a whole copy too.
