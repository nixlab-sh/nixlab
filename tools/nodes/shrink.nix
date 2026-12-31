# nixlab shrink <node> [--yes] [--dry-run] [--no-commit]: a cluster becomes
# one machine, its first master, without reinstalling it. A helper for the
# declarative way (docs/adding-nodes.md, "From a cluster to one machine"):
# it makes the one change you'd make yourself in vars.nix (profile =
# "single", kubernetes.enable = false, kubernetes.retire = true, the other
# nodes' entries and their hosts/<hostname>/ gone), shows what the lab then does by itself,
# in order (its size controller, modules/size), and what would hold it, and
# commits and pushes that once you say so (--yes: without asking). The plan
# and the holds are the lab's own (mkNixlab's size.preview.shrink: this lab
# with that change, evaluated): nothing here orchestrates anything.
{
  pkgs,
  lib,
  nixlab,
  vars,
  mkTool,
  saveHelpers,
  varsPath,
  hostsDir,
  size ? null,
  ...
}:

let
  first = nixlab.nodes.firstMaster vars;
  box = if first == null then "" else first.hostname;
  address = if first == null then null else first.address or null;
  preview = if size == null then null else size.preview.shrink;
  holds = if preview == null then [ ] else preview.holds;
  movers = if preview == null then [ ] else preview.movers;
  # (null: no transition, as one machine its settings don't evaluate as a
  # cluster any more.)
  transition = if preview == null then "shrinking" else preview.transition;
  others = lib.filterAttrs (_: n: n.hostname != box) vars.nodes;
  keep = lib.findFirst (k: vars.nodes.${k}.hostname == box) "" (lib.attrNames vars.nodes);
  othersList = lib.concatMapStringsSep ", " (n: n.hostname) (lib.attrValues others);
  list = lib.concatStringsSep ", ";
  # What it refuses, the first that holds ("" for none).
  refusal = lib.findFirst (r: r != "") "" [
    (lib.optionalString (
      vars.profile == "single"
    ) "This lab is one machine already (profile = \"single\").")
    (lib.optionalString (!vars.kubernetes.enable && others == { })
      "This lab shrinks already (kubernetes.enable = false, one node): nixlab status shows where it is."
    )
    (lib.optionalString (!vars.kubernetes.enable)
      "Without Kubernetes, move each app to the machine that stays (apps.<name>.node) and push, remove the others (nixlab remove-node), then set profile = \"single\"."
    )
    (lib.optionalString (first == null) "This lab has no master.")
    (lib.optionalString (transition == null)
      "As one machine, this lab couldn't go through a last cluster step to hand its apps back by itself: its settings with only ${box} don't evaluate as a cluster (nixlab render, after making the change by hand, says why). Fix that, or set kubernetes.runsApps = false first and turn Kubernetes off once the apps run on ${box}."
    )
  ];
  ops = import ./node-ops.nix;
in
mkTool {
  name = "shrink";
  machines = true;
  runtimeInputs = with pkgs; [
    coreutils
    gnugrep
    gnused
    gawk
    git
    jq
    nix
  ];
  text = ''
    usage() { echo "usage: nixlab shrink <node> [--yes] [--dry-run] [--no-commit]" >&2; exit 2; }
    die() { echo "$*" >&2; exit 1; }
    stay=''${1:-}
    [[ -n "$stay" ]] || usage
    shift
    yes=0 dry=0 no_commit=0
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --yes) yes=1 ;;
        --dry-run) dry=1 ;;
        --no-commit) no_commit=1 ;;
        *) usage ;;
      esac
      shift
    done
    refusal=${lib.escapeShellArg refusal}
    [[ -z $refusal ]] || die "$refusal"
    box=${lib.escapeShellArg box}
    case "$stay" in
      ${
        lib.concatStringsSep " | " (
          map lib.escapeShellArg (
            lib.unique ([ box ] ++ lib.attrNames (lib.filterAttrs (_: n: n.hostname == box) vars.nodes))
          )
        )
      }) ;;
      *) die "The apps come back natively on the first master, $box: shrink onto it (nixlab shrink $box). To keep another machine, make it the first master first (nodes.<name>.clusterInit = true)." ;;
    esac
    ${ops.shell}
    ${saveHelpers}
    file=${varsPath}

    echo "Shrinking to one machine, $box, without reinstalling it. In ${varsPath}:"
    echo "  profile = \"single\", kubernetes.enable = false, kubernetes.retire = true (it was a cluster: hand the apps back first)"
    echo "  nodes: only $box (${othersList} out, and ${hostsDir}/<hostname>/ with them)"
    echo "Pushed (one push), the lab does the rest by itself, from its next upgrade (tonight, or now: nixlab upgrade), in this order:"
    echo "  1. $box goes through the lab's last cluster step: k3s stays on, every app runs natively on $box${
      lib.optionalString (movers != [ ]) ", its data handed back from Kubernetes (${list movers})"
    }"
    echo "  2. once each one runs there with its data: ${othersList} leave the cluster, one at a time (cordoned, Longhorn's replicas moved off first, drained, k3s stopped there)"
    echo "  3. then $box turns Kubernetes off (k3s, Longhorn, MetalLB): one machine. The gateway, DNS and the VPN come back on its own address${
      lib.optionalString (address != null) " (${address})"
    }: point your router there"
    echo "  4. yours: power ${othersList} off or wipe them (they can't do that themselves); once nixlab status says the shrink finished, remove kubernetes.retire = true (nixlab doctor --fix does)"
    echo "nixlab status shows each step (and what holds it)."
    holds=(${lib.escapeShellArgs holds})
    if [[ ''${#holds[@]} -gt 0 ]]; then
      echo
      echo "It would hold there, nothing moved, the lab as it is, until:"
      printf '  - %s\n' "''${holds[@]}"
      [[ $dry == 0 ]] || exit 0
      die "Fix these in ${varsPath} first (push them), then run this again."
    fi
    [[ $dry == 0 ]] || exit 0

    if [[ $yes == 0 ]]; then
      [[ -t 0 ]] || die "Add --yes to make the change (or --dry-run to see the plan)."
      read -r -p "Change ${varsPath}$([[ $no_commit == 1 ]] || echo ", commit and push it")? [y/N] " ok
      [[ "$ok" == [yY]* ]] || die "Stopped: nothing changed."
    fi
    keys=(${lib.escapeShellArgs (lib.attrNames others)})
    hosts=(${lib.escapeShellArgs (map (n: n.hostname) (lib.attrValues others))})
    paths=("$file")
    for h in "''${hosts[@]}"; do paths+=("${hostsDir}/$h"); done
    save_check "''${paths[@]}"
    # On a copy, checked before it replaces vars.nix: Kubernetes off, every
    # other node's entry gone (last first: the line numbers stay right).
    cp "$file" "$file.new"
    ranges=()
    for k in "''${keys[@]}"; do
      range=$(entry_range "$file.new" "$k")
      [[ -n "$range" ]] || { rm -f "$file.new"; die "Can't find $k's entry in $file's nodes = { ... }: make the change by hand (kubernetes.enable = false, only $box in nodes), then commit and push."; }
      ranges+=("$range")
    done
    while read -r from to; do sed -i "''${from},''${to}d" "$file.new"; done < <(printf '%s\n' "''${ranges[@]}" | sort -rn)
    if ! grep -qE '^  profile = "cluster";' "$file.new"; then
      rm -f "$file.new"
      die "Can't find '  profile = \"cluster\";' in $file: set profile = \"single\", kubernetes.enable = false and leave only $box in nodes by hand, then commit and push."
    fi
    sed -i 's|^  profile = "cluster";|  profile = "single";|' "$file.new"
    if grep -qE '^  kubernetes.enable = ' "$file.new"; then
      sed -i 's|^  kubernetes.enable = .*|  kubernetes.enable = false;|' "$file.new"
    else
      sed -i '/^  profile = "single";/a\  kubernetes.enable = false;' "$file.new"
    fi
    sed -i '/^  kubernetes.retire = /d' "$file.new"
    sed -i '/^  kubernetes.enable = false;/a\  kubernetes.retire = true; # shrinking from a cluster: remove once nixlab status says it finished' "$file.new"
    left=$(nix-instantiate --eval --strict --json -E "let v = import ./$file.new; in { nodes = builtins.attrNames v.nodes; kube = (v.kubernetes or { }).enable or true; profile = v.profile or null; retire = (v.kubernetes or { }).retire or false; }" 2>/dev/null || echo "")
    if [[ -z "$left" ]] || [[ "$(jq -c '.nodes' <<<"$left")" != "$(jq -cn --arg k ${lib.escapeShellArg keep} '[$k]')" ]] || [[ "$(jq -r '.kube' <<<"$left")" != false ]] || [[ "$(jq -r '.profile' <<<"$left")" != single ]] || [[ "$(jq -r '.retire' <<<"$left")" != true ]]; then
      rm -f "$file.new"
      die "The change didn't leave a vars.nix with profile = \"single\", Kubernetes off and only $box: make it by hand, then commit and push."
    fi
    mv "$file.new" "$file"
    for h in "''${hosts[@]}"; do rm -rf "${hostsDir}/''${h:?}"; done
    echo "${varsPath}: profile = \"single\", kubernetes.enable = false, kubernetes.retire = true, nodes: $box."
    save "lab: shrink to one machine ($box)" "''${paths[@]}"
    echo "The lab shrinks by itself from its next upgrade (nixlab upgrade: now). nixlab status shows each step."
  '';
}
