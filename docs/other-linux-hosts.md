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
   - checks for Nix there. If it's missing, it asks before installing it with NixOS's [nix-installer](https://github.com/NixOS/nix-installer) (`curl -sSfL https://channels.nixos.org/nix-latest/nix-installer | sh -s -- install`), the installer system-manager is tested with. `--yes` answers that question for you. You can also install Nix yourself first;
   - builds the host's system there from `main` (`systemConfigs.ubox` in your flake);
   - makes it system-manager's current generation (`/nix/var/nix/profiles/system-manager-profiles`) and activates it with `sudo`.

**Upgrades:** run `nixlab deploy-host ubox` again. Unlike nodes, hosts don't upgrade themselves at night yet.

**Rolling back:** on the host, `sudo nix-env -p /nix/var/nix/profiles/system-manager-profiles --rollback`, then `sudo /nix/var/nix/profiles/system-manager-profiles/bin/activate`. To remove everything nixlab put there: `sudo /nix/var/nix/profiles/system-manager-profiles/bin/deactivate`.

## What a host has

| Capability | On a host | |
|---|---|---|
| Native apps | yes | An app's NixOS form, as on a node: the systemd units, users, groups, tmpfiles rules, `/etc` files and packages it adds over a bare NixOS, activated beside the host's own. |
| Routes | yes | Your lab's gateway (Caddy on a node, or Kubernetes' gateway) serves the app at `https://<app>.<domain>` from the host's address and the app's port, with the same exposure levels as any app. A lab that's only hosts has no gateway: the app is then at `http://<host address>:<port>`. |
| Container apps | no | An app without a NixOS form runs its image under Podman, which nixlab only sets up on its nodes so far. Run it on a node, or pick an app with a NixOS form. |
| Secrets | no | An app's Secrets (`secretEnv`, `secretFiles`, a catalog app's generated passwords) come from sops-nix on a node; a host doesn't decrypt them yet. Most catalog apps need some, so check the error message: it names what's missing. |
| Data on the NAS | no | `stateOn = "nas"` mounts the NAS from a node's configuration. Keep the data on the host. |
| Per-app backups | no | `backups.apps` backs up apps on nodes only (nixlab warns about apps on a host). Back up the app's data paths on the host yourself. |
| NixOS-only parts | no | An app whose NixOS form needs activation scripts or setuid wrappers is refused, with their names. |
| Kubernetes | no | A host never joins the cluster: an app on it must have `runtime = "native"`. |
| Core services | no | The gateway, DNS, the VPN, monitoring, the NAS, the UPS watch and Tailscale run on nodes only: `gateway.node = "ubox"` and the like are refused. |
| The machine itself | no | No disko, impermanence, boot loader, kernel or Nix settings, no users of yours, no SSH or firewall changes. They stay yours. |

Everything refused is refused when you build, with a message naming the setting and what to do instead.

## The honest limits

- **Tested on Ubuntu, in CI:** the `vm-hosts` test boots Ubuntu 24.04's cloud image (through numtide's [nix-vm-test](https://github.com/numtide/nix-vm-test)), activates a host's system there with system-manager, and checks that the app serves its page and that the host's own files are unchanged. Debian and other distributions aren't tested by nixlab. system-manager itself supports Ubuntu, Debian and NixOS, and refuses other distributions.
- **Not tested in CI:** `nixlab deploy-host`'s SSH steps (installing Nix, building on the host, activating) run against a real machine only. Try `--dry-run` first.
- **The port is open as your firewall allows.** On a node, an app's port only lets the lab's own machines in. On a host, nixlab doesn't manage the firewall: limit the port to your gateway's address yourself (`ufw allow from 192.168.1.10 to any port 4533`, for example).
- **Your NixOS state version:** an app's NixOS form is evaluated with the same state version as your nodes.

## Moving the app to a node later

Change its `node` to a node's hostname. Its data doesn't move by itself between a host and a node: copy it with [`nixlab import data`](./importing-data.md), or by hand, before you switch over.
