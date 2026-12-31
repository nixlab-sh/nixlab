# nixlab deploy-host <host> [--yes] [--dry-run]: a host's apps (vars.nix
# hosts: a Linux machine nixlab doesn't own, modules/hosts), now. Over SSH,
# as hosts.<name>.user (else username), with sudo there:
#   1. Nix: there, or (asked first; --yes answers for you) installed with
#      NixOS's nix-installer, the installer system-manager is tested with;
#   2. the host builds its system from main of gitRepository, like a node's
#      upgrade (push your changes first): systemConfigs.<name>, its
#      native apps through system-manager;
#   3. it's made system-manager's current generation (its profile: rolled
#      back with nix-env --rollback there, docs) and activated.
# Never anything else on the host: no disk, user, SSH or firewall of its own
# changes. Upgrades are this again (no timer on the host yet).
# --dry-run: what it would do, without connecting.
{
  pkgs,
  lib,
  vars,
  mkTool,
  remoteShell,
  ...
}:

let
  hosts = vars.hosts or { };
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
  nixBin = "/nix/var/nix/profiles/default/bin";
  profile = "/nix/var/nix/profiles/system-manager-profiles";
  installer = "https://channels.nixos.org/nix-latest/nix-installer";
  # The repository and branch the nodes read (gitRepository, or the
  # lab-hosted copy and its checked branch: modules/core/git-server).
  flake =
    name:
    "git+${vars._nixlab.derived.gitRepository}?ref=${vars._nixlab.derived.upgradeBranch}#systemConfigs.${name}";
in
mkTool {
  name = "deploy-host";
  runtimeInputs = with pkgs; [
    openssh
    coreutils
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
    declare -A login=(${cases (_: h: if h.user != null then h.user else vars.username)} )
    declare -A flake=(${cases (name: _: flake name)} )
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
      if [[ $yes == 0 ]]; then
        answer=""
        read -r -p "Install it there now, with NixOS's nix-installer (${installer})? [y/N] " answer || true
        [[ "$answer" == [yY]* ]] || { echo "Nothing changed. Install Nix there yourself (docs), then run this again."; exit 1; }
      fi
      step "Installing Nix on $target..." "curl -sSfL ${installer} | sh -s -- install --no-confirm"
    elif [[ $dry == 1 ]]; then
      echo "  (dry run) on $dest: if Nix isn't there, install it with ${installer} (asked first)"
    fi

    # One command there: the store path it built is what it activates.
    f=''${flake[$target]}
    step "Building $target's system from main of your repository, there, and activating it (system-manager)..." \
      "out=\$(${nixBin}/nix --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths --refresh '$f') && sudo ${nixBin}/nix-env -p ${profile} --set \"\$out\" && sudo \"\$out/bin/activate\""
    [[ $dry == 1 ]] || echo "$target is up to date with main."
  '';
}
