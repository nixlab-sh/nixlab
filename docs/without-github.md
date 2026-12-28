# Without GitHub

By default your lab's repository lives on GitHub: its CI checks every push and renders the Kubernetes manifests, Renovate opens update pull requests, and the [nodes](./glossary.md#node), Argo CD or Flux read it from there. None of that needs an account if you'd rather not have one. One setting moves it onto the lab itself:

```nix
# vars.nix
gitServer.enable = true;
```

Commit and push it as usual. At that deploy, one of your nodes (the first master, unless `gitServer.node` says otherwise) fetches the repository from `gitRepository` by itself (as the nodes read it today: public, or with credentials), with its history, its branches (the rendered one included) and its tags. Until it can, it tries again every 30 seconds. From then on the nodes and Argo CD or Flux read that copy instead, the repository never leaves your network, and every push to it is checked on the node.

Your own clone's `origin` is the one thing a deploy can't change. The next `nixlab` command you run notices and offers to point it at the lab, keeping the old one as `previous`, and pushes anything the lab doesn't have yet. `nixlab remote` does the same on its own (`--yes` doesn't ask).

**Turning it off** works the same way back: set `gitServer.enable = false;` and commit. The next `nixlab` command pushes that commit to `gitRepository` first, then to the lab (which refuses to turn itself off before `gitRepository` has the commit, because the nodes read `gitRepository` again once they deploy it), and points `origin` back. The copy on the node stays, unused, until you delete it (`/var/lib/nixlab-git`).

A lab that never had a repository anywhere else (`nixlab start` or `nixlab keep`, answering `lab` where it asks where your repo lives) starts with an empty one on its first master and no `gitRepository` at all.

## How it works

- **You push over SSH** to `git@<node address>:lab.git` (`gitServer.user`, `gitServer.name`), with your own key (`clusterSshKey`, the one you reach the nodes with). That user runs git's own commands and nothing else: no shell, no forwarding.
- **A push to `main` is checked before it's taken**, on the node, by the same steps CI runs on GitHub: the leak guard (no secret in plain text), the [generated Secrets](./secrets.md), every node's configuration evaluated, and the Kubernetes manifests rendered. If any step fails, the push is refused with its error, `main` stays where it was, and no node ever sees it. Pushes to other branches aren't checked; the rendered branch (`renderedBranch`) can't be pushed at all, and `main` can't be deleted.
- **After it's taken,** the Secrets the check generated are committed on top of your push (`git pull` gets them, as with CI's commit on GitHub), and the rendered manifests are committed to `renderedBranch`, which Argo CD or Flux syncs.
- **The nodes and the cluster read it** over plain HTTP, read-only, at `http://<node address>:9418/lab.git` (`gitServer.port`), open to `lan.subnet` only. The nightly upgrade (or continuous deploys with comin, see [Updates](./updates.md)) builds `main` from there.

The node needs its fixed address (`nodes.<name>.address`): everything else reads the repository there.

## Memory and time

The check renders your whole lab and evaluates every node's configuration, like CI does. On the node that takes the memory of a `nix flake check` of your lab: plan on roughly 2 GB free for a small lab, more for many apps or nodes. It runs at the lowest CPU and disk priority (`nice 19`, idle I/O), so your apps keep the machine, and it is stopped after `gitServer.check.timeoutMinutes` (45 by default), refusing the push. The first check after an update of nixlab or nixpkgs downloads them; later ones reuse what's already in the node's store.

On a machine with little memory, give the hosting node swap, point `gitServer.node` at a bigger node, or keep the repository on GitHub.

## What you give up

- **Hosted CI.** The checks run on your node, on push, instead of on GitHub's machines; the node does the work.
- **Renovate.** Nothing opens update pull requests. Updates come with [`nixlab update`](./updates.md), run by hand: it lists what's out of date and applies one update at a time, each checked, and you push.
- **An off-site copy for free.** GitHub was one. With [per-app backups](./backups.md) (`backups.apps`) on, the repository is backed up with them, into its own restic repository in the same S3 target, on the same schedule (`restic-nixlab-git snapshots` on the node lists them). Every clone of it, yours included, is a whole copy too.
- **A web UI** to browse it, review changes or open issues.

## Coming: Forgejo

The next step, on top of this one: Forgejo from the [App Catalog](./catalog.md) as the lab's git server, with a web UI, Forgejo Actions running the same checks, and Renovate against it.
