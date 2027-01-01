# Leaving nixlab

nixlab shouldn't be a trap. `nixlab eject` turns your lab into a NixOS flake that no longer depends on nixlab: no nixlab flake input, no nixlab command, and your machines keep running and keep rebuilding from it. Your data stays where it is, and your secrets stay encrypted for the keys they already have.

```sh
nixlab eject ../my-homelab-ejected --dry-run   # what it would write
nixlab eject ../my-homelab-ejected
cd ../my-homelab-ejected && git init && git add -A && nix flake check
```

It writes a new directory (an existing one must be empty) and changes nothing in your lab's repository.

## What you get

| File | What it is |
|---|---|
| `flake.nix` | One `nixosConfigurations.<node>` per node in `vars.nix`. Its inputs are nixlab's own (nixpkgs, sops-nix, disko, impermanence, comin, nixidy) and any of yours, written out as plain flake inputs. |
| `flake.lock` | Your lab's `flake.lock` with nixlab's entry taken out and its inputs moved up: every input stays at the exact revision your machines were built with. |
| `platform/` | A copy of the nixlab source your lab runs (its `lib/`, `modules/`, `catalog/`, `pins/`, and the licence: MIT). |
| your files | Everything git tracks in your repository (`vars.nix`, `hosts/`, `apps/`, `catalog/`, `pins/`, `secrets.yaml`, `secrets/k8s/`, `.sops.yaml`, ...), unchanged, but what only made sense with nixlab (below). |
| `manifests/` | With Kubernetes: the rendered manifests (the same render CI pushes for Argo CD, `nixlab render`), as plain YAML. |
| `README.md` | How to deploy, where each app's data and backups are and how to restore them with plain restic, where the secrets are and how to open them with plain sops, and what stops working. |

## Why a copy of nixlab, not "plain NixOS"

A nixlab machine isn't a list of NixOS options you could print out and paste back: its systemd units run scripts nixlab generates, its apps are NixOS modules built from catalog entries, its settings are typed and checked across each other. Rendering all that back to hand-written NixOS would give you thousands of lines nobody could maintain, and it wouldn't build the same machines.

So the ejected flake builds your machines from the same source they were built from before, copied into `platform/`, with your `vars.nix`. The result is self-contained and runnable: the same systems, bit for bit (nixlab's tests check that an ejected lab evaluates to exactly the system the lab itself builds), with no input you don't control. It is not "plain" NixOS: `platform/` is nixlab's code, readable and yours to change, but you're maintaining a fork of it from now on, not a configuration of your own design. If you want hand-written NixOS in the end, eject first, then replace `platform/`'s parts with your own modules one at a time, deploying after each.

## Deploying

The nodes keep running what they run; nothing changes on them until you deploy. Then, per node (its name in `vars.nix`'s `nodes`):

```sh
nixos-rebuild switch --flake .#<node> --target-host <you>@<its address> --sudo
```

The nodes' nightly upgrade (and continuous deploys, if they were on) keep building `main` of your lab's repository (`gitRepository`): push the ejected repository there and they build it from then on, or turn `autoUpgrade` off in `vars.nix` and deploy by hand. A new machine installs with [nixos-anywhere](https://github.com/nix-community/nixos-anywhere) and the age key on it before its first boot.

## Your data, backups and secrets

- **Data** stays on the nodes, where each app kept it. The README lists every app's directories (native apps) and claims (Kubernetes).
- **Backups** stay where they were. Per-app backups are plain [restic](https://restic.net) repositories, one per volume, under your S3 target's `volsync/` ([Backups](./backups.md)): the README gives the repository address and the `restic` commands to list and restore them, with the password and keys read from your secrets by sops. Longhorn's own backups restore through Longhorn, as before.
- **Secrets** stay encrypted: `secrets.yaml` and `secrets/k8s/`, with `.sops.yaml`, for the same age keys ([Managing Secrets](./secrets.md)). They open with plain `sops` and your age key; keep a copy of that key off your machines.

`nixlab eject` never decrypts anything, never prints a secret, and never copies your age key. It refuses to run when a secrets file in your repository isn't SOPS-encrypted, or a private key or age secret key is committed in plain text: encrypt or remove it first.

## What stops working

- **The `nixlab` command** on your workstation: `start`, `install`, `add-node`, `grow`, `secrets`, `backup`, `restore`, `import`, `status`, `upgrade`, `doctor` and the rest. Use `nixos-rebuild`, `sops` and `restic` directly. The commands on the nodes come with their configuration and keep working.
- **nixlab's updates:** new releases, catalog updates and the Renovate preset. `nix flake update` still updates nixpkgs and the other inputs; `platform/` only changes when you change it.
- **The runtime switch's handovers** (moving an app between Kubernetes and native), growing and shrinking the cluster: nixlab's commands did those steps.
- **nixlab's CI workflows:** the render pushed for Argo CD, the generated secrets, the checks. With Kubernetes, `nix build .#nixidyEnvs.x86_64-linux.homelab.environmentPackage` still renders the manifests; committing them to the branch Argo CD syncs from (`renderedBranch`) is yours to do.

These files of your repository stay behind: `flake.nix` and `flake.lock` (replaced), `renovate.json5` (nixlab's Renovate preset), `.github/` (nixlab's workflows) and `AGENTS.md`/`CLAUDE.md` (instructions about nixlab's commands). If your `flake.nix` gave `mkFlake` more than `src = ./.` (extra NixOS modules, apps, ...), eject says so: the ejected `flake.nix` takes the same options, next to `src`.

## Coming back

Ejecting doesn't touch your lab's repository: until you push the ejected one in its place, nothing changed. Coming back later is the other way round: your `vars.nix`, `hosts/`, `apps/` and secrets are still a nixlab lab's; put a nixlab `flake.nix` next to them (`nix flake init -t github:nixlab-sh/nixlab/v0.45.0`'s), and re-apply whatever you changed in `platform/` as settings or `extraNixosModules`.
