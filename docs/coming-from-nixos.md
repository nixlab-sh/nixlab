# Coming From Your Own Flake

*For existing NixOS users. Starting fresh? Skip this page and go to [Getting Started](./getting-started.md).*

This page is for you if you already run NixOS with a flake of your own: your own modules, agenix or sops, a reverse proxy you configured. It says what nixlab takes over, what stays yours, and how the two fit together.

## Your lab is a flake that uses nixlab

nixlab is a [flake](./glossary.md#flake) you *use*, not a repository you copy. Your lab's repository is small and holds only your configuration. Its `flake.nix` is a few lines:

```nix
{
  inputs.nixlab.url = "github:nixlab-sh/nixlab/v0.45.0";
  outputs = { nixlab, ... }: nixlab.lib.mkFlake { src = ./.; };
}
```

Upgrading nixlab means changing that one release in `inputs.nixlab.url` (Renovate opens the pull request for you). `nixlab start` creates the repository from a template once; after that, nothing of nixlab's is copied into it.

## What nixlab takes over

On every machine, nixlab owns the operating system's base and the platform on top of it:

- **The system itself:** boot, the disk layout, the clean root on every boot (only `/persist` is kept), networking, the firewall, users and SSH. The disk layout (with its boot loader) and the clean root are switches: off, nixlab goes into a NixOS machine you already have, without repartitioning or wiping it ([below](#use-nixlab-inside-your-existing-flake-or-machine)).
- **How apps are reached:** the gateway (Traefik or Cilium's on Kubernetes, Caddy without it), certificates, DNS, single sign-on and the VPN.
- **Running and keeping apps:** Kubernetes (k3s) and its GitOps controller when you use it, backups, monitoring, updates.

## Your reverse proxy

nixlab's gateway serves every app on ports 80 and 443, so a second reverse proxy of your own can't run next to it. What you can do instead:

- **Without Kubernetes, nixlab's gateway is Caddy.** Add your own sites to it from a module in `extraNixosModules`; they merge with nixlab's (below: ten or more at once).
- **On Kubernetes, the gateway is Traefik** (or Cilium's). Tune Traefik through `overrides.traefik.values` in `vars.nix`.
- **Better, for services you'd like nixlab to manage:** turn them into apps ([Apps in Depth](./app-modules.md)). They then get the gateway, certificates, single sign-on and backups like everything else.

Replacing nixlab's gateway with your own isn't supported: app routing, certificates and the login all depend on it. See [Customizing nixlab](./customizing.md) for every way to change things without forking.

### Ten or more vhosts at once

Without Kubernetes, adding many existing sites to Caddy is no harder than one:

```nix
# ./modules/my-sites.nix
{ lib, ... }:
let
  sites = {
    "grafana.old.example.com" = 3000;
    "paperless.old.example.com" = 8000;
    "jellyfin.old.example.com" = 8096;
    # ...
  };
in
{
  services.caddy.virtualHosts = lib.mapAttrs (_: port: {
    extraConfig = "reverse_proxy 127.0.0.1:${toString port}";
  }) sites;
}
```

A whole existing Caddyfile can go in as is with `services.caddy.extraConfig = builtins.readFile ./Caddyfile;`, as long as its sites don't clash with nixlab's. Change one of nixlab's own settings with `lib.mkForce`.

## Adopt step by step

**Try it first:** `sh nixlab.sh try` runs a whole demo lab on your computer, and `sh nixlab.sh try --keep <folder>` then turns it into your real lab ([Try it](./try.md#keeping-it)) - worth doing even as an existing NixOS user, to see what nixlab's own modules do before touching your machine.

### Keep this machine running as is, put nixlab in front of it

nixlab can go into this machine as it is ([Use nixlab inside your existing flake or machine](#use-nixlab-inside-your-existing-flake-or-machine)), or run on separate hardware or a VM with its gateway in front of whatever still answers on this one: a route (`routes.<name>` in `vars.nix`) works the same for a plain NixOS service as for anything else - see [Coming From Docker Compose: Keep your Docker box, put nixlab in front of it](./coming-from-docker-compose.md#keep-your-docker-box-put-nixlab-in-front-of-it).

### Move one service at a time

Turn the service into a catalog app, a [`composeApp`](./coming-from-docker-compose.md#compose-files-as-one-app) if it's containerized, or your own app ([Apps in Depth](./app-modules.md)) if neither fits, then bring its data over - [`nixlab import data`](./importing-data.md) for a catalog app, or by hand ([Bringing Your Data: doing it by hand instead](./importing-data.md#doing-it-by-hand-instead)) for your own - and delete its route.

### Bringing nixlab into this machine directly

Turn off the two layers that own the machine outright, and import the node into your own flake: [Use nixlab inside your existing flake or machine](#use-nixlab-inside-your-existing-flake-or-machine). Nothing is repartitioned or wiped; your filesystems, boot loader and everything on the root stay. Reinstalling the machine as a nixlab node instead (`nixlab install`) is the same irreversible disk-erasing step as any fresh install ([Before you install](./getting-started.md#before-you-install)).

### Leaving again

`nixlab eject` writes your lab out as a flake without nixlab, building the same machines from a copy of nixlab's source ([Leaving nixlab](./eject.md)).

## Use nixlab inside your existing flake or machine

Two layers of nixlab own a machine's OS outright, and both are on for a machine nixlab installs:

- **The disk layout** (`os.ownsDisks`): at install, nixlab partitions and formats the disk (`nodes.<name>.disk`, with disko: an ESP, LVM, btrfs subvolumes for `/`, `/persist` and `/nix`) and boots it with GRUB.
- **The wipe at boot** (`os.wipesOnBoot`): `/` is a fresh btrfs subvolume at every boot, and only what nixlab keeps in `/persist` survives (impermanence). It needs nixlab's disk layout.

Turn both off, and nixlab runs inside a NixOS machine you already have: its filesystems and `hardware-configuration.nix`, its boot loader and everything on its root stay as they are. Every path nixlab keeps (an app's data, k3s' state, `/var/log`) stays a plain path where it is, the same path either way; nothing is bind-mounted over what the machine already keeps there. sshd keeps the machine's own host keys (`/etc/ssh/`).

```nix
# lab/vars.nix (your lab's settings, in a folder of your flake)
{
  os = {
    ownsDisks = false;
    wipesOnBoot = false;
  };
  nodes.box = {
    hostname = "box";
    master = true;
    address = "192.168.1.10";
    # no disk: nixlab never installs this machine
  };
  # ... domain, apps, the rest of your settings, as in any lab
}
```

One node only: `nodes.<name>.ownsDisks` and `nodes.<name>.wipesOnBoot` (null takes `os.*`).

Your flake imports the node as one NixOS module, `nixosModules.<name>` of the lab:

```nix
{
  inputs.nixlab.url = "github:nixlab-sh/nixlab/v0.45.0";
  outputs =
    { nixlab, ... }:
    let
      lab = nixlab.lib.mkFlake { src = ./lab; };
    in
    {
      # Named after the node: its nightly upgrade (autoUpgrade) builds
      # nixosConfigurations.<name> of gitRepository, this flake's repo.
      nixosConfigurations.box = nixlab.inputs.nixpkgs.lib.nixosSystem {
        modules = [
          ./configuration.nix # yours, with its hardware-configuration.nix
          lab.nixosModules.box
        ];
      };
      # nixlab's commands for the lab: nix run .#secrets, .#render, ...
      inherit (lab) apps;
    };
}
```

- **Its nixpkgs is nixlab's** (`nixlab.inputs.nixpkgs`), the one nixlab is tested against. With your own, make it follow nixlab's (`inputs.nixpkgs.follows = "nixlab/nixpkgs";`). nixlab sets `nixpkgs.config.allowUnfree` and an overlay, so a configuration with `nixpkgs.pkgs` set from outside doesn't take it.
- **Put your age key on the machine** at `/persist/etc/sops-nix/keys.txt` (root, mode 0400) before the first switch, yourself: nothing installs it here (`nixlab install` refuses such a node). For example, from your workstation: `scp ~/.config/sops/age/keys.txt box:keys.txt && ssh -t box 'sudo install -D -m 0400 keys.txt /persist/etc/sops-nix/keys.txt && rm keys.txt'`. sops-nix decrypts the lab's secrets with it. `/persist` is a plain directory here; nothing wipes it.
- **Switch with `nixos-rebuild switch --flake .#box`.** `nixlab install` refuses a node with `ownsDisks` off, and the lab's own `nixosConfigurations`/`colmena` (what `nixlab upgrade` builds) don't have your `configuration.nix`.
- **Module arguments:** the node module takes none: it reads the lab from its own option (`nixlab.top`, set by the module itself), so your `nixosSystem`'s `specialArgs` are yours alone, whatever their names. (Your own modules on the node don't get nixlab's `hostname`, `username`, `userVars`, ... as arguments either: read `config.networking.hostName`, or the lab's settings from `config.nixlab.top.lab.settings`.)

### The warnings and refusals

Nothing repartitions or wipes a machine by accident:

- **At evaluation:** `nixosModules.<name>` warns while that node's `ownsDisks` or `wipesOnBoot` is still on (a configuration of your own is a machine nixlab didn't install: its disk layout would replace your filesystems, the wipe would empty your root at the next boot).
- **In `vars.nix`:** `wipesOnBoot` without `ownsDisks`, `encrypt` without `ownsDisks`, and `ownsDisks` without a `disk` are refused, each naming the node.
- **`nixlab install`** (and `nixlab start`, `add-node`, `replace-node`, `grow`, which install through it) refuses a node with `ownsDisks` off. For any other node, before it erases anything, it looks at the disk over SSH. Partitions or filesystems on a machine that isn't a nixlab node (every node nixlab installed has `/etc/nixlab/installed`) are shown, with their sizes, labels and mount points (never a file's contents), and erased only once you type the node's name at a terminal; without a terminal it stops there. Not being able to look stops it too. `--wipe`, given by you on the command, erases without looking: no nixlab command passes it for you (`--yes` only skips the first question, not this one).
- **`nixlab reinstall`** checks the running node for `/etc/nixlab/installed` first (the installer it reboots into can't see it): there, it reinstalls as asked; without it, the same: its disks shown, its name typed at a terminal, or nothing happens.

### Still owned by nixlab

The boot loader follows `ownsDisks` and sshd's host keys follow `wipesOnBoot`. The rest of the base system is nixlab's on an imported machine too; your own settings merge with it like any NixOS module, and `lib.mkForce` wins over it:

| Piece | What nixlab sets | Proposal |
|---|---|---|
| Users | `username` (a normal user in `wheel`, passwordless sudo, `clusterSshKey`, its password from `user_password` in `secrets.yaml`) and root's password | A switch that only adds `clusterSshKey` to an existing user, leaving passwords and sudo yours |
| SSH | sshd on, keys only, no root login (nixlab deploys and upgrades over it) | Keep it on; make the hardening defaults yours to override without `mkForce` |
| Firewall | on, with the ports its services need and nftables rules for apps and the LAN | Keep it (apps' isolation depends on it); your own rules merge already |
| Networking, Nix, upgrades | hostname, `/etc/hosts` for the nodes, Nix settings, the nightly upgrade from `gitRepository` (name your configuration after the node, or `autoUpgrade.enable = false`) | Keep; each already takes your overrides |

## What stays yours

| In your repo | What it is |
|---|---|
| `vars.nix` | Your settings: machines, domain, apps, choices. Typed, so mistakes fail before anything deploys. |
| `apps/` | Your own apps, beyond the catalog. See [Apps in Depth](./app-modules.md). |
| `catalog/` | Catalog entries of your own, or your versions of nixlab's. See [Writing a Catalog Entry](./catalog-entries.md). |
| `hosts/<name>/hardware-configuration.nix` | Each machine's hardware, read at install. |
| `secrets.yaml`, `secrets/k8s/` | Your secrets, encrypted with [sops](https://github.com/getsops/sops) and your [age key](./glossary.md#age-key). See [Secrets](./secrets.md). |
| `pins/` | Images, charts and releases you pin yourself. |

And if you want your own flake back: [Leaving again](#leaving-again) above.

## Bringing your own NixOS modules

`mkFlake` takes your own modules next to nixlab's:

```nix
outputs = { nixlab, ... }: nixlab.lib.mkFlake {
  src = ./.;
  extraNixosModules = [ ./modules/my-tweaks.nix ];  # added to every machine
};
```

`extraAppModules` does the same for Kubernetes apps, and `extraVarsModules` adds settings of your own to `vars.nix`. Anything your modules write outside `/persist` is gone at the next boot; to keep a folder, list it in `environment.persistence."/persist".directories`.

## Secrets: coming from agenix

nixlab uses sops (through sops-nix) with [age](https://age-encryption.org) keys. There's no automatic converter from agenix; moving over is a one-time manual step:

1. **Your key.** If your agenix secrets are encrypted to an age key, you can reuse that key file as nixlab's (`~/.config/sops/age/keys.txt`). If they're encrypted to SSH keys, keep using those to decrypt them below, and let `nixlab init` create a new age key for nixlab (convert an SSH key with [ssh-to-age](https://github.com/Mic92/ssh-to-age) only if you want one key for both).
2. **Decrypt each secret** the way you do today: `agenix -d secret.age`, or `age -d -i <your key> secret.age`.
3. **Set it in nixlab:** `nixlab secrets list` shows every value your lab needs; `nixlab secrets set <name>` asks for each one and encrypts it for your machines. A secret of your own (for your own modules) goes into `secrets.yaml` the same way.

Delete the decrypted copies afterwards.
