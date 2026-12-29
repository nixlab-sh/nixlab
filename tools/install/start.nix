# nixlab start: your first lab, step by step, without the docs. One machine
# for now (grow it into a cluster later with nixlab grow). It asks only what it can't
# find out, and drives the other tools: init (keys and secrets), discover
# and pair (the machine on your network, with the code on its screen),
# add-node (its entry and the install). It ends with your apps' addresses
# and what to set on your router.
#
# Every question can be answered ahead (tests, scripts): the lab's own
# (tools/install/questions.nix lists them), NIXLAB_MACHINE (its address),
# NIXLAB_NODE_NAME, NIXLAB_DISK, NIXLAB_YES=1.
# nixlab.sh passes how the machine starts the installer: NIXLAB_BOOT_METHOD
# (usb|netboot|ssh|later), NIXLAB_USB_WRITTEN (set once it wrote the stick),
# NIXLAB_ISO_PATH (where it's cached, with netboot or later). With
# NIXLAB_BOOT_METHOD=ssh, this step only asks the machine's name: the
# machine already runs Linux, with SSH, and is installed with its own
# command afterwards, not through pairing. On macOS, nixlab.sh also passes
# what only the Mac can see: NIXLAB_LAN_SUBNET, NIXLAB_LAN_GATEWAY,
# NIXLAB_DISCOVERED_FILE.
{
  pkgs,
  mkTool,
  varsPath,
  tools,
  ...
}:

let
  # You, your lab's shape, network, domain and repo: asked the same way by
  # nixlab keep.
  questions = import ./questions.nix;
in
mkTool {
  name = "start";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gnused
    pkgs.gnugrep
    pkgs.iproute2
    pkgs.curl
    pkgs.jq
    pkgs.git
    pkgs.openssh
  ];
  text = ''
    vars=${varsPath}
    ${questions}
    confirmed() { [[ ''${NIXLAB_YES:-} == 1 ]]; }

    printf '%snixlab start%s: your first lab, step by step.\n' "$bold" "$off"
    hint "Enter accepts the answer in [brackets]. Ctrl-C stops; run it again to go on."

    ask_you
    ask_shape
    ask_network
    ask_domain
    ask_repo

    # --- keys and secrets --------------------------------------------------
    step "Keys and secrets"
    # (The settings changed above: init syncs the cluster's Secrets for them.)
    NIXLAB_SETTINGS_CHANGED=1 NIXLAB_SHAPE=$shape ${tools.init}/bin/nixlab-init
    if [[ -n $token ]]; then printf '%s' "$token" | ${tools.secrets}/bin/nixlab-secrets set cloudflare_token >/dev/null; say "OK: Cloudflare token stored, encrypted."; fi

    # --- the machine -------------------------------------------------------
    step "Your machine"
    method=''${NIXLAB_BOOT_METHOD:-usb}
    wipe=""
    if [[ $method == ssh ]]; then
      say "It already runs Linux, with SSH: no installer needed."
      ask NIXLAB_NODE_NAME "A name for it:" home; name=$reply
    else
      if [[ -n ''${NIXLAB_USB_WRITTEN:-} ]]; then
        say "Boot it from the USB stick you just wrote."
      elif [[ $method == netboot ]]; then
        say "Run this, from another terminal, here: nixlab netboot"
        say "Then boot the machine from the network."
      elif [[ $method == later && -n ''${NIXLAB_ISO_PATH:-} ]]; then
        say "Write the installer (kept at $NIXLAB_ISO_PATH) to a USB stick, then boot from it"
        say "(the boot menu key: F12, F11, F8 or Esc on most PCs, F7 on Beelink, F10 on Intel NUCs)."
      else
        say "Start it from nixlab's installer:"
        say "  - a USB stick: download the installer from"
        say "    https://github.com/nixlab-sh/nixlab/releases/latest (nixlab-installer-x86_64-linux.iso, or aarch64 for ARM),"
        say "    write it to a stick (balenaEtcher, or: sudo dd if=<file> of=/dev/<stick> bs=4M), and boot from it"
        say "    (the boot menu key: F12, F11, F8 or Esc on most PCs, F7 on Beelink, F10 on Intel NUCs);"
        say "  - or the network: on a Linux machine here, nixlab netboot."
      fi
      say "It shows a pairing code on its screen and is found here within a minute."
      address=''${NIXLAB_MACHINE:-}
      while [[ -z $address ]]; do
        found=$(${tools.discover}/bin/nixlab-discover --json 2>/dev/null || echo '[]')
        count=$(jq length <<<"$found")
        if [[ $count -ge 1 ]]; then
          jq -r 'to_entries[] | "   \(.key + 1)) \(.value.host)  \(.value.address)  \(.value.arch)"' <<<"$found"
          read -r -p "   Which one? [1] (or type an address) " pick </dev/tty
          pick=''${pick:-1}
          if [[ $pick =~ ^[0-9]+$ && $pick -le $count ]]; then address=$(jq -r ".[$((pick - 1))].address" <<<"$found"); else address=$pick; fi
        else
          printf '\r   Waiting for a machine on your network... (or type its address and Enter) '
          if read -r -t 5 typed </dev/tty && [[ -n $typed ]]; then address=$typed; fi
        fi
      done
      printf '\n'
      hw=$(${tools.pair}/bin/nixlab-pair "$address" --json)
      say "$(jq -r '"\(.arch), \(.cpus) CPUs, \(.memory / 1073741824 | floor) GB RAM, TPM: \(if .tpm then "yes" else "no" end)"' <<<"$hw")"
      jq -r '.disks[] | select(.type == "disk") | "     /dev/\(.name)  \(.size / 1000000000 | floor) GB  \(.tran // "")  \(.model // "")"' <<<"$hw"
      ask NIXLAB_NODE_NAME "A name for this machine:" home; name=$reply
      ask NIXLAB_DISK "Install on (ERASED):" "$(jq -r '.proposedDisk // "/dev/sda"' <<<"$hw")"; disk=$reply

      if ! confirmed; then
        printf '\n   %sThis erases %s on %s and installs nixlab as "%s".%s\n' "$bold" "$disk" "$address" "$name" "$off"
        read -r -p "   Type the name to go ahead: " confirm </dev/tty
        [[ $confirm == "$name" ]] || { say "Stopped; nothing was changed on the machine."; exit 1; }
        # You typed it, having read that the disk is erased: whatever is
        # on it (without, the install stops at a disk with data on it).
        wipe=--wipe
      fi
    fi

    # --- commit, push, install ---------------------------------------------
    step "Saving your lab"
    git add -A
    git diff --cached --quiet || commit "nixlab start"
    push_repo

    if [[ $method == ssh ]]; then
      step "Install it"
      say "Once it's reachable: nixlab install $name root@<its address>"
      hint "(from this folder; it reads its hardware, partitions the disk, and installs nixlab)"
      exit 0
    fi

    step "Installing (10 to 30 minutes)"
    # (Committed and pushed below, as the rest is, unless NIXLAB_GITHUB=no.)
    NIXLAB_INSTALL=''${NIXLAB_INSTALL:-} ${tools.addNode}/bin/nixlab-add-node "$name" "root@$address" --master --disk "$disk" --address "$address" --yes $wipe --no-commit
    git add -A
    git diff --cached --quiet || commit "hosts: $name"
    if [[ ''${NIXLAB_GITHUB:-yes} != no ]] && git remote get-url origin >/dev/null 2>&1; then
      git push -q 2>/dev/null || hint "Couldn't push the machine's hardware config: git push, later."
    fi

    # --- done --------------------------------------------------------------
    step "Your lab is up"
    mac=$(jq -r .mac <<<"$hw")
    say "Log in: ssh -i ~/.ssh/nixlab-cluster $user@$address"
    say "Your apps: nixlab status --offline    The whole lab: nixlab status"
    printf '\n   %sOn your router%s (its admin page, usually http://%s):\n' "$bold" "$off" "$gateway"
    say "  - reserve $address for $mac (DHCP reservation), so the machine keeps its address;"
    say "  - set the DNS server it hands out to $address, so every device finds your apps by name."
    if [[ $cloudflare == false ]]; then
      say "  - on each device, trust your lab's own certificate authority once, so browsers don't warn:"
      if [[ $shape == simple ]]; then
        say "    scp $user@$address:/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt nixlab-ca.crt"
      else
        say "    how to get it: https://nixlab.sh/docs/services.html#cert-manager"
      fi
      say "    then open the certificate file and mark it trusted (macOS: Keychain Access; phones: install it as a profile)."
    fi
    say ""
    say "Add apps: apps.<name>.enable = true in vars.nix (the App Catalog), then commit and push."
  '';
}
