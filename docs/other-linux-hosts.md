# Running nixlab apps on Ubuntu, Debian and other Linux

You have a machine that runs Ubuntu or Debian and should keep doing so: it has other jobs, someone else looks after it, or you just aren't ready to reinstall it. nixlab can still run apps there. Such a machine is a **host**: nixlab puts apps on it with Nix, through [system-manager](https://github.com/numtide/system-manager) (Nix-managed systemd units and `/etc` files on a distribution that isn't NixOS), beside whatever already runs there. It never touches the host's disks, users, SSH or firewall.

A host is not a node. A node is a machine nixlab owns: it installs NixOS on it, erases its disk, and runs Kubernetes and the core services there. A host only runs apps.

## Set one up

1. **In `vars.nix`,** add the host and put an app on it by its hostname:

   ```nix
   hosts.ubox = {
     hostname = "ubox";
     address = "192.168.1.30"; # fixed (a DHCP reservation)
     # user = "you";            # your user there, with sudo (default: username)
   };
   apps.navidrome = {
     enable = true;
     runtime = "native";
     node = "ubox";
   };
   ```

   An app of your own in `apps/` works the same way: `nixlab.app { ...; runtime = "native"; node = "ubox"; nixos = { ... }; }`.

2. **Push** the change: the host builds from `main` of your repository, like a node's upgrade.

3. **Deploy** it:

   ```sh
   nixlab deploy-host ubox --dry-run   # the steps, without connecting
   nixlab deploy-host ubox
   ```

   Over SSH, `deploy-host`:
   - checks for Nix there. If it's missing, it asks before installing it with NixOS's [nix-installer](https://github.com/NixOS/nix-installer), the installer system-manager is tested with: the release nixlab pins for the host's platform (`pins/default.nix`, with its file's SHA-256), downloaded there and checked against that hash before it runs. `--yes` answers that question for you. You can also install Nix yourself first;
   - makes the host's own age key there, once (`/var/lib/nixlab-host/age.key`, root's), and gives it a rule of its own in `.sops.yaml` (`nixlab secrets add-recipient <key> --host ubox`): it opens only `secrets/hosts/ubox/`, the host's own copies of the Secrets its apps read, encrypted for your recipients and that key. Then `nixlab secrets sync-hosts` writes those copies from `secrets/k8s/` (and deletes the ones no app on the host reads any more), committed and pushed. Your own key never goes to the host;
   - builds the host's system there from `main` (`systemConfigs.ubox` in your flake);
   - makes it system-manager's current generation (`/nix/var/nix/profiles/system-manager-profiles`) and activates it with `sudo`.

**Upgrades:** like a node, with `autoUpgrade.enable` (the default) the host builds `main` and switches to it every night, after the nodes (in the same order: each host one `autoUpgrade.spacingMinutes` after the one before, by name). A `main` that doesn't build there, or doesn't activate, leaves the last good system running (`journalctl -u nixlab-upgrade` says why). Run `nixlab deploy-host ubox` to upgrade now.

**Rolling back:** on the host, `sudo nix-env -p /nix/var/nix/profiles/system-manager-profiles --rollback`, then `sudo /nix/var/nix/profiles/system-manager-profiles/bin/activate`. To remove everything nixlab put there: `sudo /nix/var/nix/profiles/system-manager-profiles/bin/deactivate`.

## What a host has

| Capability | On a host | |
|---|---|---|
| Native apps | yes | An app's NixOS form, as on a node: the systemd units, users, groups, tmpfiles rules, `/etc` files and packages it adds over a bare NixOS, activated beside the host's own. |
| Container apps | yes | An app without a NixOS form runs its image (pinned by digest, as `pins/` has it) under Podman, as on a node. Podman itself comes from nixpkgs with it: an existing Podman or Docker on the host is left alone (an existing `/etc/containers` is refused by system-manager rather than overwritten). |
| Secrets | yes | An app's Secrets (`secretEnv`, `secretFiles`, a catalog app's generated passwords, per-app backups' S3 keys) through sops-nix, decrypted there with the host's own age key (above), never yours, from the host's own copies: that key opens nothing else. |
| Per-app backups | yes | `backups.apps` as on a node: the same restic units, S3 target, repositories and handover markers, on `backups.apps.schedule`. |
| Nightly upgrades | yes | With `autoUpgrade.enable`, after the nodes (above). |
| Routes | yes | Your lab's gateway (Caddy on a node, or Kubernetes' gateway) serves the app at `https://<app>.<domain>` from the host's address and the app's port, with the same exposure levels as any app. A lab that's only hosts has no gateway: the app is then at `http://<host address>:<port>`. |
| Data on the NAS | no | `stateOn = "nas"` mounts the NAS from a node's configuration. Keep the data on the host. |
| NixOS-only parts | no | An app whose NixOS form needs activation scripts or setuid wrappers is refused, with their names. |
| Kubernetes | no | A host never joins the cluster: an app on it must have `runtime = "native"`. |
| Core services | no | The gateway, DNS, the VPN, monitoring, the NAS, the UPS watch and Tailscale run on nodes only: `gateway.node = "ubox"` and the like are refused. |
| The machine itself | no | No disko, impermanence, boot loader, kernel or Nix settings, no users of yours, no SSH or firewall changes. They stay yours. |

Everything refused is refused when you build, with a message naming the setting and what to do instead.

## The honest limits

- **Tested on Ubuntu and Debian, in CI:** `vm-hosts-ubuntu` and `vm-hosts-debian` boot Ubuntu 24.04's and Debian 13's cloud images (through numtide's [nix-vm-test](https://github.com/numtide/nix-vm-test)), activate a host's system there with system-manager, and check an app's NixOS form with its env from a Secret decrypted with the host's key, an app's image under Podman, a per-app backup reaching an S3 target, that a nightly upgrade that can't build leaves the system running, and that the host's own files are unchanged. Other distributions aren't tested by nixlab; system-manager itself supports Ubuntu, Debian and NixOS, and refuses others.
- **Not tested in CI:** `nixlab deploy-host`'s SSH steps (installing Nix, making the key, building on the host, activating), and a nightly upgrade that does build (the test images have no Nix of their own), run against a real machine only. Try `--dry-run` first.
- **A host's key opens only its own apps' Secrets.** nixlab doesn't harden a host, so one taken over must not give away the lab: its key is a recipient of `secrets/hosts/<host>/` alone, never of `secrets/k8s/` or `secrets.yaml`. Move an app off the host and the next `nixlab secrets sync` (or `deploy-host`) deletes its copies there; a value you change is copied again the same way. (`tool-hosts-secrets` checks the rules, a sandboxed sops run.) Its copies of the per-app backups' S3 keys are the lab's shared ones, so a host with per-app backups can reach the whole backup bucket.
- **The port is open as your firewall allows.** On a node, an app's port only lets the lab's own machines in. On a host, nixlab doesn't manage the firewall: limit the port to your gateway's address yourself (`ufw allow from 192.168.1.10 to any port 4533`, for example).
- **Your NixOS state version:** an app's NixOS form is evaluated with the same state version as your nodes.

## Moving the app to a node later

Change its `node` to a node's hostname. Its data doesn't move by itself between a host and a node: copy it with [`nixlab import data`](./importing-data.md), or by hand, before you switch over.
