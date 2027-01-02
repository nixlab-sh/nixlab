# nixlab deploy-host <host> [--yes] [--dry-run]: a host's apps (vars.nix
# hosts: a Linux machine nixlab doesn't own, modules/hosts), now. Over SSH,
# as hosts.<name>.user (else username), with sudo there:
#   1. Nix: there, or (asked first; --yes answers for you) installed with
#      NixOS's nix-installer, the installer system-manager is tested with;
#   2. its own age key, made there once (never yours), a recipient of its
#      own copies of its apps' Secrets only (secrets/hosts/<name>/: nixlab
#      secrets add-recipient --host, then sync-hosts each time, committed
#      and pushed);
#   3. the host builds its system from main of gitRepository, like a node's
#      upgrade (push your changes first): systemConfigs.<name>, its
#      native apps through system-manager;
#   4. it's made system-manager's current generation (its profile: rolled
#      back with nix-env --rollback there, docs) and activated.
# Never anything else on the host: no disk, user, SSH or firewall of its own
# changes. Upgrades: nightly on the host itself (autoUpgrade), or this again.
# --dry-run: what it would do, without connecting.
{
  pkgs,
  lib,
  vars,
  mkTool,
  remoteShell,
  # nixlab secrets (tools/secrets/secrets.nix): add-recipient.
  secretsTool,
  ...
}:

let
  hosts = vars.hosts or { };
  # (The tools' settings may have a host as written: its options' defaults
  # here, modules/hosts/options.nix.)
  systemOf = h: h.system or "x86_64-linux";
  # [<name|hostname>]=<value>, for each host.
  cases =
    f:
    lib.concatStrings (
      lib.mapAttrsToList (
        name: h:
        lib.concatMapStrings (k: " [${lib.escapeShellArg k}]=${lib.escapeShellArg (f name h)}") (
          lib.unique [
            name
            h.hostname
          ]
        )
      ) hosts
    );
  inherit (import ../../modules/hosts/paths.nix)
    nixBin
    profile
    ageKey
    ;
  # Nix's installer, pinned (pins/default.nix releases.nix-installer-<system>:
  # a version, and the file's hash): downloaded on the host and checked
  # against it before it runs. "" for a system it has no build for.
  installers = (import ../../lib/pins.nix { inherit lib; }).nixlab.releases;
  installerOf =
    system:
    let
      r = installers."nix-installer-${system}" or null;
    in
    if r == null then
      ""
    else
      "${r.url} ${
        builtins.convertHash {
          inherit (r) hash;
          toHashFormat = "base16";
        }
      }";
  nix = "${nixBin}/nix --extra-experimental-features 'nix-command flakes'";
  # The repository and branch the nodes read (gitRepository, or the
  # lab-hosted copy and its checked branch: modules/core/git-server).
  repo = "git+${vars._nixlab.derived.gitRepository}?ref=${vars._nixlab.derived.upgradeBranch}";
  flake = name: "${repo}#systemConfigs.${name}";
in
mkTool {
  name = "deploy-host";
  runtimeInputs = with pkgs; [
    openssh
    coreutils
    gnugrep
    secretsTool
  ];
  text = ''
    ${remoteShell}
    SSH=''${NIXLAB_SSH:-ssh}
    usage="usage: nixlab deploy-host <host> [--yes] [--dry-run]"
    target="" dry=0 yes=0 has=""
    for a in "$@"; do
      case "$a" in
        --dry-run) dry=1 ;;
        --yes) yes=1 ;;
        -*) echo "$usage" >&2; exit 2 ;;
        *) target=$a ;;
      esac
    done
    declare -A addr=(${cases (_: h: h.address)} )
    declare -A login=(${cases (_: h: if (h.user or null) != null then h.user else vars.username)} )
    declare -A flake=(${cases (name: _: flake name)} )
    declare -A key=(${cases (name: _: name)} )
    declare -A installer=(${cases (_: h: installerOf (systemOf h))} )
    declare -A agePkg=(${cases (_: h: "${repo}#legacyPackages.${systemOf h}.nixlabHost.age")} )
    if [[ -z "$target" ]]; then echo "$usage" >&2; exit 2; fi
    if [[ -z "''${addr[$target]:-}" ]]; then
      echo "No host \"$target\" in vars.nix hosts: ${
        if hosts == { } then
          "there are none yet (docs: Running nixlab apps on Ubuntu, Debian and other Linux)"
        else
          "name one of ${lib.concatStringsSep ", " (lib.attrNames hosts)}"
      }." >&2
      exit 1
    fi
    dest="''${login[$target]}@''${addr[$target]}"
    # On the host, as you (a terminal, for sudo's password).
    there() { $SSH -t -o ConnectTimeout=10 "$dest" "$(remote_line "$1")"; }
    step() {
      echo "$1"
      [[ $dry == 1 ]] && { echo "  (dry run) on $dest: $2"; return 0; }
      there "$2"
    }
    [[ $dry == 0 ]] || echo "Dry run: nothing changes."

    if [[ $dry == 0 ]]; then
      has=$($SSH -o BatchMode=yes -o ConnectTimeout=10 "$dest" "$(remote_line "if test -x ${nixBin}/nix; then echo yes; else echo no; fi")" || true)
      [[ -n "$has" ]] || { echo "Can't reach $target over SSH as $dest (hosts.<name>.user, its address, your SSH key there?)." >&2; exit 1; }
    fi
    if [[ $dry == 0 && "$has" == no ]]; then
      echo "Nix isn't installed on $target ($dest)."
      read -r url sha <<<"''${installer[$target]}"
      [[ -n "''${url:-}" ]] || { echo "nixlab has no Nix installer pinned for $target's platform (hosts.<name>.system): install Nix there yourself (docs), then run this again." >&2; exit 1; }
      if [[ $yes == 0 ]]; then
        answer=""
        read -r -p "Install it there now, with NixOS's nix-installer ($url)? [y/N] " answer || true
        [[ "$answer" == [yY]* ]] || { echo "Nothing changed. Install Nix there yourself (docs), then run this again."; exit 1; }
      fi
      # Downloaded, checked against its pinned hash, and only then run.
      step "Installing Nix on $target..." "d=\$(mktemp -d) && curl -sSfL -o \"\$d/nix-installer\" '$url' && echo '$sha  '\"\$d/nix-installer\" | sha256sum -c --quiet && chmod +x \"\$d/nix-installer\" && sudo \"\$d/nix-installer\" install --no-confirm; rc=\$?; rm -rf \"\$d\"; exit \$rc"
    elif [[ $dry == 1 ]]; then
      echo "  (dry run) on $dest: if Nix isn't there, install it with NixOS's nix-installer, pinned: ''${installer[$target]:-none for its platform} (checked against that sha256 first; asked first)"
    fi

    f=''${flake[$target]}
    # Its own age key, made there once with age as the host's system pins
    # it; its public key back here.
    a=''${agePkg[$target]} k=''${key[$target]}
    keygen="age=\$(${nix} build --no-link --print-out-paths --refresh '$a') && { sudo test -f ${ageKey} || { sudo install -d -m 0700 ${dirOf ageKey} && sudo \"\$age/bin/age-keygen\" -o ${ageKey} 2>/dev/null; }; } && sudo \"\$age/bin/age-keygen\" -y ${ageKey}"
    if [[ $dry == 1 ]]; then
      echo "Its own age key, made there once (never yours), for its own apps' Secrets only..."
      echo "  (dry run) on $dest: $keygen"
      echo "  (dry run) here: nixlab secrets add-recipient <its public key> --host $k, if .sops.yaml doesn't have it yet, then nixlab secrets sync-hosts (committed and pushed)"
    else
      echo "Its own age key (made there once, never yours)..."
      pub=$(there "$keygen" | tr -d '\r' | grep -E '^age1[0-9a-z]+$' | tail -1) || true
      [[ -n "$pub" ]] || { echo "Couldn't make or read $target's age key (${ageKey})." >&2; exit 1; }
      if ! grep -qF "$pub" .sops.yaml; then
        echo "$target's key ($pub): a rule of its own, for its apps' Secrets only..."
        nixlab-secrets add-recipient "$pub" --host "$k"
      fi
      # Its copies of its apps' Secrets, as they are now (an app moved off
      # it takes its copies, and the key on them, along).
      nixlab-secrets sync-hosts
    fi

    # One command there: the store path it built is what it activates.
    step "Building $target's system from main of your repository, there, and activating it (system-manager)..." \
      "out=\$(${nix} build --no-link --print-out-paths --refresh '$f') && sudo ${nixBin}/nix-env -p ${profile} --set \"\$out\" && sudo \"\$out/bin/activate\""
    [[ $dry == 1 ]] || echo "$target is up to date with main."
  '';
}
