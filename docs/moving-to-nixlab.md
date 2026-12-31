# Moving to nixlab

This part is for you if you already run a homelab somewhere else and want to move it to nixlab. It covers trying nixlab safely, bringing your apps and their data over, and keeping a way back.

## How a move works

1. **Try it first, without touching your current setup.** `sh nixlab.sh try` runs a whole demo lab on your computer, and `sh nixlab.sh try --keep <folder>` then makes it your real lab ([Try it](./try.md)). Or run nixlab in a virtual machine (see [Before you install](./getting-started.md#before-you-install)), or on a spare machine. Your current setup keeps running the whole time.
2. **Take stock of what you run.** List your apps, where each one keeps its data, which use a database, and the addresses and DNS names you rely on.
3. **Map each app to nixlab.**
   - **It's in the [App Catalog](./catalog.md):** turn it on with one line, such as `apps.jellyfin.enable = true;`.
   - **It isn't, but you have a Compose file for it:** run that file as is, as one app ([Apps in Depth](./app-modules.md)).
   - **Anything else:** describe it as an app of your own ([Apps in Depth](./app-modules.md)).
4. **Bring the data over,** one app at a time: [Bringing Your Data](./importing-data.md).
5. **Switch over** your DNS and router settings once each app works on nixlab. Keep the old setup until you're sure; switching back is a DNS change.
6. **Leaving again** stays possible after that: `nixlab eject` writes your lab out as a NixOS flake without nixlab, with your data where it is and your secrets still encrypted ([Leaving nixlab](./eject.md)).

You don't have to do this all at once, or on separate hardware: nixlab's gateway can sit in front of whatever you keep running (`routes.<name>` in `vars.nix`), apps moving over one at a time as you're ready for each. Every guide below has its own **Adopt step by step** section for that path.

## From where

| You're coming from | Start here |
|---|---|
| Your own NixOS flake | [Coming From Your Own Flake](./coming-from-nixos.md), also [inside your existing flake or machine](./coming-from-nixos.md#use-nixlab-inside-your-existing-flake-or-machine), without a reinstall |
| Docker Compose (also Portainer, Dockge, Komodo) | [Coming From Docker Compose](./coming-from-docker-compose.md) |
| Unraid | [Coming From Unraid](./coming-from-unraid.md) |
| TrueNAS SCALE | [Coming From TrueNAS SCALE](./coming-from-truenas.md) |
| Synology (Container Manager) | [Coming From Synology](./coming-from-synology.md) |
| CasaOS, Umbrel, YunoHost, Runtipi | [Coming From App Platforms](./coming-from-app-platforms.md) |
| Proxmox (one container or VM per app) | [Coming From Proxmox](./coming-from-proxmox.md) |
| Kubernetes with Helm (Flux or Argo CD) | [Coming From Kubernetes](./coming-from-kubernetes.md), or keep your cluster: [Running nixlab's Apps on Your Own Cluster](./running-apps-on-your-cluster.md) |
| A Linux machine that stays Ubuntu or Debian | [Running nixlab apps on Ubuntu, Debian and other Linux](./other-linux-hosts.md): nixlab runs apps on it as a host, without reinstalling it |

`nixlab import data` copies a catalog app's existing data in ([Bringing Your Data](./importing-data.md)). Commands for the rest of the mapping (a Compose file split into apps, secrets and DNS records) are on the [roadmap](./roadmap.md). Until then, these pages show the manual way, step by step.
