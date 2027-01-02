# nixlab add-wg-user <device> [--user <name>] [--group <group>] [--ip
# <address>]: a VPN device of one of the lab's users (users.<name>, default:
# the user named like the device), start to finish: its entry in vars.nix
# (users.<name>.vpn.<device>, written as a line of its own in users), its
# keys (the public key in the VPN server's Secret, secrets/k8s/; the private
# one in secrets.yaml), committed and pushed, then its client config, as
# text, as a QR code for the phone app, and saved as ./<device>.conf.
#   --show <device>    the config and QR code again
#   --remove <device>  out of vars.nix, its keys out of the secrets (its
#                      user stays)
#   --no-commit        change the files, don't commit or push
# Everything that comes from your settings (the free VPN addresses, the
# groups, Pi-hole's IP) is worked out here, in Nix; the script reads vars.nix
# as it is now too (a user added since this tool was built counts), makes
# keys, calls sops and edits vars.nix, refusing a layout it doesn't know.
{
  pkgs,
  lib,
  vars,
  mkTool,
  saveHelpers,
  secretsPath,
  varsPath,
  secretsTool,
  initTool,
  ...
}:

let
  k8s = vars._nixlab.derived;
  vpnOn = k8s.layers.vpn || k8s.nativeVpn;
  # Clients start at .2 (the server is .1).
  candidates = map k8s.vpn.address (lib.range 2 254);
  # The VPN's (modules/core/vpn): a new user's AllowedIPs, the client
  # config's text.
  coreVpn = import ../../modules/core/vpn { inherit lib; };
  defaultAllowed = coreVpn.defaultAllowedIPs k8s;
  # The devices this tool was built with (every user's: derived
  # wireguardUsers, flat by device): name, address, AllowedIPs.
  known = lib.mapAttrsToList (name: u: {
    inherit name;
    inherit (u) ip;
    allowedIPs = if u.allowedIPs or null == null then defaultAllowed else u.allowedIPs;
  }) k8s.wireguardUsers;
  # The users it was built with.
  knownUsers = lib.attrNames (vars.users or { });
  groups = k8s.vpn.groupNames;
  q = lib.escapeShellArg;
in
mkTool {
  name = "add-wg-user";
  runtimeInputs = with pkgs; [
    sops
    wireguard-tools
    qrencode
    git
    gawk
    gnugrep
    coreutils
    nix
  ];
  text = ''
    usage() {
      echo "Usage: nixlab add-wg-user <device> [--user <name>] [--group <group>] [--ip <address>] [--no-commit]" >&2
      echo "       nixlab add-wg-user --show <device>" >&2
      echo "       nixlab add-wg-user --remove <device> [--no-commit]" >&2
      exit 2
    }
    mode=add name="" user="" group=family ip="" no_commit=0
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --show|--remove|--group|--ip|--user)
          [[ $# -ge 2 ]] || usage
          case "$1" in
            --show) mode=show; name=$2 ;;
            --remove) mode=remove; name=$2 ;;
            --group) group=$2 ;;
            --ip) ip=$2 ;;
            --user) user=$2 ;;
          esac
          shift 2; continue ;;
        --no-commit) no_commit=1 ;;
        -*) usage ;;
        *) [[ -z "$name" ]] || usage; name=$1 ;;
      esac
      shift
    done
    [[ -n "$name" ]] || usage
    [[ "$name" =~ ^[a-z][a-z0-9_-]*$ ]] || { echo "Device name: lowercase letters, digits, - and _." >&2; exit 1; }
    [[ -n "$user" ]] || user=$name
    [[ "$user" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "--user $user: a user's name is lowercase letters, digits and -." >&2; exit 1; }
    ${saveHelpers}

    vars=${q varsPath}
    secrets=${q secretsPath}
    wgsecret=''${NIXLAB_SECRETS_DIR:-secrets/k8s}/${k8s.namespaces.wireguard}/wireguard-secrets.yaml
    known=${q (lib.concatMapStrings (u: "${u.name} ${u.ip} ${u.allowedIPs}\n") known)}
    known_users=${q (lib.concatMapStrings (u: "${u}\n") knownUsers)}
    conffile="$NIXLAB_CALLER_DIR/$name.conf"
    # (The edited copy of vars.nix, never left behind.)
    trap 'rm -f "$vars.new"' EXIT

    # --- vars.nix, as it is now ----------------------------------------------
    # The users block: "start end" line numbers (start's line opens it,
    # end's closes it), or nothing when it isn't the layout this edits.
    block() {
      awk '
        /^  users[[:space:]]*=/ { n++ }
        /^  users = \{[[:space:]]*\};[[:space:]]*$/ { s = NR; e = NR; next }
        /^  users = \{[[:space:]]*$/ { s = NR; next }
        s && !e && /^  \};[[:space:]]*$/ { e = NR }
        END { if (n == 1 && s && e) print s, e }
      ' "$vars"
    }
    # The device's entry inside it, the way this tool writes it (a line
    # <user>.vpn.<device> = {, uncommented): "first last" line numbers.
    entry_lines() {
      awk -v s="$1" -v e="$2" -v n="$name" '
        NR > s && NR < e && !f && $0 ~ "^[[:space:]]*[^#]*[.]vpn[.]\"?" n "\"?[[:space:]]*=[[:space:]]*[{]" { f = NR }
        f && !l && NR >= f && /[}];[[:space:]]*(#.*)?$/ { l = NR }
        END { if (f && l) print f, l }
      ' "$vars"
    }
    # One setting of the entry (ip, allowedIPs): its quoted value.
    entry_value() {
      sed -n "$1,$2p" "$vars" | grep -oP "(^|[{;[:space:]])$3[[:space:]]*=[[:space:]]*\"\K[^\"]*" | head -n 1 || true
    }
    # vars.nix (or a copy) evaluates, with the device ($2: its address) or without.
    evaluates() {
      local file=$1 want=$2 got
      got=$(nix-instantiate --eval --strict -E "let us = (import $PWD/$file).users or { }; ds = builtins.foldl' (a: u: a // (u.vpn or { })) { } (builtins.attrValues us); in if ds ? \"$name\" then ds.\"$name\".ip else \"\"" 2>/dev/null) || return 1
      [[ $got == "\"$want\"" ]]
    }
    # The user is declared: in vars.nix as it is now, or (when it doesn't
    # evaluate on its own) the ones this tool was built with.
    user_declared() {
      local got
      if got=$(nix-instantiate --eval --strict -E "(import $PWD/$vars).users or { } ? \"$user\"" 2>/dev/null); then
        [[ $got == true ]]
      else
        grep -qxF "$user" <<<"$known_users"
      fi
    }
    # The edited copy ($vars.new) is right: it evaluates, with the user's
    # address $1 (or without the user: ""). Else it refuses, vars.nix as it was.
    check_vars() {
      evaluates "$vars.new" "$1" && return 0
      # A vars.nix that doesn't evaluate on its own (it reads other files the
      # way only the flake can): at least it must still parse.
      if ! nix-instantiate --eval -E "import $PWD/$vars" >/dev/null 2>&1 && nix-instantiate --parse "$vars.new" >/dev/null 2>&1; then
        return 0
      fi
      rm -f "$vars.new"
      echo "Couldn't edit $vars safely (the result didn't evaluate); it's unchanged. Edit users.$user.vpn by hand (docs: VPN Users)." >&2
      exit 1
    }
    put_vars() { cat "$vars.new" > "$vars" && rm -f "$vars.new"; }
    read -r bstart bend < <(block) || true
    layout_refusal="Can't find users in $vars the way nixlab writes it (a line '  users = {' and its closing '  };'): edit it by hand (docs: VPN Users)."

    # --- the client config ---------------------------------------------------
    decrypt() { sops --decrypt --extract "$2" "$1"; }
    has() { sops --decrypt --extract "$2" "$1" >/dev/null 2>&1; }
    # show_config <private key> <address> <AllowedIPs>: printed, as a QR
    # code, and saved as ./<name>.conf (only you can read it; git ignores it).
    show_config() {
      local server_public endpoint conf rel exclude
      server_public=$(decrypt "$wgsecret" '["stringData"]["server-public-key"]')
      endpoint=$(decrypt "$wgsecret" '["stringData"]["wg-server-endpoint"]')
      conf=$(cat <<EOF
    ${coreVpn.clientConfig {
      privateKey = "$1";
      address = "$2/32";
      inherit (k8s.vpn) dns;
      serverKey = "$server_public";
      endpoint = "$endpoint:${toString coreVpn.port}";
      allowedIPs = "$3";
    }}
    EOF
    )
      printf '\nClient config for %s\n============================\n%s\n\n' "$name" "$conf"
      echo "Scan it with the WireGuard app (phones):"
      qrencode -t ansiutf8 <<<"$conf"
      (umask 077; printf '%s\n' "$conf" > "$conffile")
      chmod 600 "$conffile"
      # Inside the repository: git ignores it (only here: .git/info/exclude).
      case "$conffile" in
        "$PWD"/*)
          rel=''${conffile#"$PWD"/}
          if exclude=$(git rev-parse --git-path info/exclude 2>/dev/null); then
            mkdir -p "$(dirname "$exclude")"
            grep -qxF "/$rel" "$exclude" 2>/dev/null || echo "/$rel" >> "$exclude"
          fi ;;
      esac
      echo
      echo "Saved as $conffile (only you can read it; it holds $name's private key)."
      echo "(Home services only. Non-admin peers may only reach Pi-hole DNS, the VPN"
      echo "proxy and their group's allowedNetworks; add those networks to AllowedIPs if"
      echo "the group has any. Admin peers can use \"AllowedIPs = 0.0.0.0/0, ::/0\" to send"
      echo "all traffic through home. A full tunnel on a non-admin peer cuts its internet.)"
    }

    case "$mode" in
    # --- --show ----------------------------------------------------------------
    show)
      uip="" uallowed=""
      read -r _ uip uallowed < <(grep "^$name " <<<"$known") || true
      if [[ -n "$bstart" ]] && read -r f l < <(entry_lines "$bstart" "$bend"); then
        uip=$(entry_value "$f" "$l" ip); uallowed=$(entry_value "$f" "$l" allowedIPs)
      fi
      [[ -n "$uip" ]] || { echo "$name isn't a VPN device in $vars (users.<name>.vpn)." >&2; exit 1; }
      [[ -n "$uallowed" ]] || uallowed=${q defaultAllowed}
      has "$secrets" "[\"''${name}_wg_private_key\"]" \
        || { echo "$secrets has no private key for $name (''${name}_wg_private_key): only users made by nixlab add-wg-user have one." >&2; exit 1; }
      [[ -f "$wgsecret" ]] || { echo "$wgsecret not found (run: nixlab secrets sync)." >&2; exit 1; }
      show_config "$(decrypt "$secrets" "[\"''${name}_wg_private_key\"]")" "$uip" "$uallowed"
      ;;

    # --- --remove ----------------------------------------------------------------
    remove)
      [[ -n "$bstart" ]] || { echo "$layout_refusal" >&2; exit 1; }
      read -r f l < <(entry_lines "$bstart" "$bend") || { echo "$name isn't a VPN device in $vars written the way nixlab writes it (a line <user>.vpn.$name = { in users): remove it by hand." >&2; exit 1; }
      save_check "$vars" "$secrets" "$wgsecret"
      awk -v f="$f" -v l="$l" 'NR < f || NR > l' "$vars" > "$vars.new"
      check_vars ""
      put_vars
      echo "Removed $name from $vars."
      changed=("$vars")
      if [[ -f "$secrets" ]] && has "$secrets" "[\"''${name}_wg_private_key\"]"; then
        sops unset "$secrets" "[\"''${name}_wg_private_key\"]"
        echo "Removed their private key from $secrets."
        changed+=("$secrets")
      fi
      if [[ -f "$wgsecret" ]] && has "$wgsecret" "[\"stringData\"][\"''${name}_wg_public_key\"]"; then
        sops unset "$wgsecret" "[\"stringData\"][\"''${name}_wg_public_key\"]"
        echo "Removed their public key from $wgsecret."
        changed+=("$wgsecret")
      fi
      if [[ -f "$conffile" ]]; then rm -f "$conffile"; echo "Deleted $conffile."; fi
      save "VPN: remove $name" "''${changed[@]}"
      echo "Once deployed, $name can't connect any more."
      ;;

    # --- add -------------------------------------------------------------------
    add)
      # (A test at run time, not text left out: with the VPN off, a plain
      # exit here made the rest of `add` unreachable code, which
      # shellcheck refuses, so the tool, and the nixlab command with it,
      # didn't build.)
      vpn_on=${if vpnOn then "1" else "0"}
      if [[ $vpn_on != 1 ]]; then
        echo "The VPN is off in $vars (vpn.enable): turn it on first (docs: VPN Users)." >&2
        exit 1
      fi
      case "$group" in
        ${lib.concatStringsSep "|" (map q groups)}) ;;
        *) echo "--group $group: not a VPN group (${lib.concatStringsSep ", " groups}; vpn.groups adds more)." >&2; exit 1 ;;
      esac
      [[ -n "$bstart" ]] || { echo "$layout_refusal" >&2; exit 1; }
      if grep -q "^$name " <<<"$known" || entry_lines "$bstart" "$bend" | grep -q .; then
        echo "$name is already a VPN device in $vars (its config: nixlab add-wg-user --show $name)." >&2
        exit 1
      fi
      user_declared || {
        echo "$user isn't one of the lab's users: declare users.$user in $vars first (an email and a displayName; docs: People), or pick one with --user." >&2
        exit 1
      }

      save_check "$vars" "$secrets" "$wgsecret"
      # What the keys need first: secrets.yaml (nixlab init), the VPN
      # server's Secret (nixlab secrets sync). (Before the edit: init
      # changes vars.nix too.)
      if [[ ! -f "$secrets" ]]; then
        echo "No $secrets yet: creating the keys and secrets first."
        ${initTool}/bin/nixlab-init
      fi
      if [[ ! -f "$wgsecret" ]]; then
        echo "No $wgsecret yet: running nixlab secrets sync first."
        ${secretsTool}/bin/nixlab-secrets sync --no-nodes
      fi
      [[ -f "$wgsecret" ]] || { echo "$wgsecret still doesn't exist after nixlab secrets sync: is the VPN on in $vars?" >&2; exit 1; }
      read -r bstart bend < <(block) || true
      [[ -n "$bstart" ]] || { echo "$layout_refusal" >&2; exit 1; }

      # The addresses taken: the ones this tool knows, and vars.nix's now.
      used=$(
        { cut -d' ' -f2 <<<"$known"
          sed -n "$((bstart + 1)),$((bend - 1))p" "$vars" | grep -v '^[[:space:]]*#' | grep -oP '(^|[{;[:space:]])ip[[:space:]]*=[[:space:]]*"\K[^"]+' || true
        } | sort -u
      )
      candidates=(${lib.concatStringsSep " " candidates})
      if [[ -n "$ip" ]]; then
        printf '%s\n' "''${candidates[@]}" | grep -qxF "$ip" \
          || { echo "--ip $ip: use .2 to .254 of the VPN's subnet, ${k8s.vpn.subnet}." >&2; exit 1; }
        ! grep -qxF "$ip" <<<"$used" || { echo "--ip $ip: another device has it." >&2; exit 1; }
      else
        for c in "''${candidates[@]}"; do grep -qxF "$c" <<<"$used" || { ip=$c; break; }; done
        [[ -n "$ip" ]] || { echo "No free VPN address left in ${k8s.vpn.subnet}." >&2; exit 1; }
      fi

      # The edit, checked before anything else changes.
      E=$(cat <<EOF
        "$user".vpn."$name" = {
          ip              = "$ip";
          group           = "$group";          # ${lib.concatStringsSep " | " groups}
          publicKeySecret = "''${name}_wg_public_key";
          allowedIPs      = "${defaultAllowed}";
          description     = "";
          enabled         = true;
        };
    EOF
    )
      if [[ $bstart == "$bend" ]]; then
        # users = { }; opened up.
        E="$E" awk -v s="$bstart" 'NR == s { print "  users = {"; print ENVIRON["E"]; print "  };"; next } 1' "$vars" > "$vars.new"
      else
        E="$E" awk -v e="$bend" 'NR == e { print ENVIRON["E"] } 1' "$vars" > "$vars.new"
      fi
      check_vars "$ip"

      private=$(wg genkey)
      public=$(printf '%s' "$private" | wg pubkey)
      # Values via stdin, so the private key never shows up in the process
      # list. The public key is for the VPN server; the private one stays in
      # your secrets.yaml, for --show.
      printf '"%s"' "$public" | sops set --value-stdin "$wgsecret" "[\"stringData\"][\"''${name}_wg_public_key\"]"
      printf '"%s"' "$private" | sops set --value-stdin "$secrets" "[\"''${name}_wg_private_key\"]"
      put_vars
      echo "Added $user's device $name to $vars: $ip, group $group."
      save "VPN: add $name" "$vars" "$secrets" "$wgsecret" || status=$?
      show_config "$private" "$ip" ${q defaultAllowed}
      echo
      echo "Again later: nixlab add-wg-user --show $name    Remove: nixlab add-wg-user --remove $name"
      exit "''${status:-0}"
      ;;
    esac
  '';
}
