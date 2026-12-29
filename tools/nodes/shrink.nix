# nixlab shrink <node> [--poweroff] [--yes] [--dry-run] [--no-commit]: a
# cluster with Kubernetes becomes one machine (profile = "single", no
# Kubernetes) without reinstalling the one that stays, the first master,
# in two runs:
#   1. vars.nix gets kubernetes.runsApps = false, committed and pushed: at
#      the next upgrade every app without a runtime of its own leaves
#      Kubernetes for the first master, natively, its data handed over
#      (modules/apps/handover: the retire Job, then the node's takeover,
#      through its per-app backups on S3);
#   2. run again once each app's takeover on that machine is done (it
#      checks, over SSH): Kubernetes off (committed and pushed), the other
#      nodes leave (nixlab remove-node), then profile = "single". At its next
#      upgrade the machine stops k3s; Longhorn, MetalLB and the cluster's
#      etcd go with it (their state stays on its disk, unused).
#
# What a push alone can't do: say which apps run on Kubernetes now and
# whether their data can come along, and wait for the handovers before
# Kubernetes goes. Built from the lab (appsData, catalogApps), it refuses
# before changing anything when an app can't run without Kubernetes, would
# move without a way to carry its data (no per-app backups to S3), or can't
# carry it at all, and when the machine that stays can't be one machine on
# its own (no fixed address; the edge proxy).
{
  pkgs,
  lib,
  nixlab,
  vars,
  mkTool,
  saveHelpers,
  sshHelpers,
  varsPath,
  catalogApps ? null,
  ...
}:

let
  d = vars._nixlab.derived;
  kube = vars.kubernetes.enable;
  step1 = vars.kubernetes.runsApps;
  transport = vars.backups.apps.enable && d.backups.appsRepository != null;
  first = nixlab.nodes.firstMaster vars;
  entries = if catalogApps == null then { } else catalogApps.catalog;
  handover = if catalogApps == null then { } else catalogApps.handover;
  # The catalog's apps, enabled, that leave Kubernetes with it.
  onKube = lib.filter (
    n:
    (vars.apps.${n}.runtime or null) == null
    && lib.elem "kubernetes" (nixlab.catalog.runtimesOf entries.${n})
  ) (lib.attrNames handover);
  pinned = lib.filter (n: (vars.apps.${n}.runtime or null) == "kubernetes") (lib.attrNames handover);
  nativeless = lib.filter (n: !(lib.elem "native" (nixlab.catalog.runtimesOf entries.${n}))) onKube;
  # Those with data to bring along.
  movers = lib.filter (
    n:
    !(lib.elem n nativeless)
    && lib.any (v: (v.native or null) != null) (lib.attrValues handover.${n}.volumes)
  ) onKube;
  stuck = lib.filter (n: !handover.${n}.move.enable) movers;
  list = lib.concatStringsSep ", ";
  # What it refuses, the first that holds ("" for none).
  refusal = lib.findFirst (r: r != "") "" [
    (lib.optionalString (
      vars.profile == "single"
    ) "This lab is one machine already (profile = \"single\").")
    (lib.optionalString (!kube)
      "Without Kubernetes, move each app to the machine that stays (apps.<name>.node) and push, remove the others (nixlab remove-node), then set profile = \"single\"."
    )
    (lib.optionalString (first == null) "This lab has no master.")
    (lib.optionalString (pinned != [ ])
      "These apps are set to run on Kubernetes: ${list pinned}. Set apps.<name>.runtime = \"native\" (or leave it unset), or turn them off, then run this again."
    )
    (lib.optionalString (nativeless != [ ])
      "These apps can't run without Kubernetes: ${list nativeless}. Turn them off (apps.<name>.enable = false), then run this again."
    )
    (lib.optionalString (movers != [ ] && !transport)
      "These apps keep data on Kubernetes: ${list movers}. It comes along through their per-app backups on S3, which are off: turn them on first (backups.apps.enable, backups.target = \"s3://...\": docs/backups.md#per-app-backups), push, and run this again."
    )
    (lib.optionalString (stuck != [ ])
      "These apps can't take their data off Kubernetes: ${
        lib.concatMapStringsSep "; " (n: "${n} (${handover.${n}.move.reason})") stuck
      }. Start them fresh natively (apps.<name>.fresh = true), or turn them off, then run this again."
    )
    (lib.optionalString (first != null && address == null)
      "On its own, ${first.hostname} is reached at its fixed address: set nodes.<name>.address for it in ${varsPath}, push, then run this again."
    )
    (lib.optionalString d.edge.enable "One machine has no address for the edge proxy: turn it off (edge.enable = false), push, then run this again.")
  ];
  box = if first == null then "" else first.hostname;
  address = if first == null then null else first.address or null;
  others = lib.filter (n: n.hostname != box) (lib.attrValues vars.nodes);
in
mkTool {
  name = "shrink";
  machines = true;
  runtimeInputs = with pkgs; [
    coreutils
    gnugrep
    gnused
    git
    nix
    openssh
  ];
  text = ''
    usage() { echo "usage: nixlab shrink <node> [--poweroff] [--yes] [--dry-run] [--no-commit]" >&2; exit 2; }
    die() { echo "$*" >&2; exit 1; }
    ${saveHelpers}
    stay=''${1:-}
    [[ -n "$stay" ]] || usage
    shift
    pass=() dry=0 no_commit=0
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --poweroff | --yes) pass+=("$1") ;;
        --dry-run) dry=1 ;;
        --no-commit) no_commit=1; pass+=("$1") ;;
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
    file=${varsPath}
    step1=${if step1 then "1" else "0"}

    if [[ $step1 == 1 ]]; then
      echo "Shrinking to one machine, $box, without reinstalling it. Step 1 of 2:"
      echo "  ${varsPath}: kubernetes.runsApps = false; committed and pushed"
      echo "  at the next upgrade (tonight, or now: nixlab upgrade), the apps leave Kubernetes for $box, natively${
        lib.optionalString (movers != [ ]) ", their data handed over (${list movers})"
      }"
      echo "Then, once nixlab status shows each one running there, run nixlab shrink $box again (step 2: Kubernetes off, the other machines out)."
      [[ $dry == 0 ]] || exit 0
      grep -qE '^  profile = "cluster";' "$file" || die "Can't find '  profile = \"cluster\";' in $file: set kubernetes.runsApps = false by hand, push, then run this again."
      save_check "$file"
      sed -i '/^  profile = "cluster";/a\  kubernetes.runsApps = false;  # nixlab shrink, step 1: apps natively first' "$file"
      save "lab: shrink, step 1: apps leave Kubernetes for $box" "$file"
      exit 0
    fi

    # --- step 2: each app's data is on the machine that stays ---------------
    ${sshHelpers}
    ssh_to=${lib.escapeShellArg (if first == null then "" else nixlab.nodes.sshAddress first)}
    pending=()
    movers=(${lib.escapeShellArgs movers})
    for app in "''${movers[@]}"; do
      state=$(on "$ssh_to" "cat /run/nixlab/handover/$app.takeover 2>/dev/null" | cut -d' ' -f3 || true)
      case "$state" in
        ok | restored) ;;
        *) pending+=("$app (''${state:-not yet there})") ;;
      esac
    done
    [[ ''${#pending[@]} == 0 ]] || die "Not every app runs on $box with its data yet: ''${pending[*]}. Upgrade (nixlab upgrade) and wait (nixlab status), then run this again: Kubernetes, with their data, stays until then."
    echo "Shrinking to one machine, $box. Step 2 of 2 (every app runs there with its data):"
    echo "  ${varsPath}: kubernetes.enable = false; committed and pushed"
    echo "  nixlab remove-node ${lib.concatMapStringsSep " " (n: n.hostname) others} ''${pass[*]}"
    echo "  ${varsPath}: profile = \"single\"; committed and pushed"
    echo "At the next upgrade $box stops k3s (Longhorn, MetalLB and etcd with it); the gateway, DNS and the VPN come back on its own address${
      lib.optionalString (address != null) " (${address})"
    }: point your router there."
    [[ $dry == 0 ]] || exit 0
    save_check "$file"
    sed -i -e '/^  kubernetes.runsApps = false;/d' -e 's|^  kubernetes.enable = true;.*|  kubernetes.enable = false;|' "$file"
    grep -qE '^  kubernetes.enable = false;' "$file" \
      || sed -i '/^  profile = "cluster";/a\  kubernetes.enable = false;  # apps run natively, no k3s (docs: Without Kubernetes)' "$file"
    save "lab: shrink, step 2: Kubernetes off" "$file"
    # (NIXLAB_REMOVE_NODE: the tests' stand-in.) A fresh evaluation, which
    # knows Kubernetes is off: nothing to drain.
    if [[ -n "''${NIXLAB_REMOVE_NODE:-}" ]]; then "$NIXLAB_REMOVE_NODE" ${
      lib.concatMapStringsSep " " (n: lib.escapeShellArg n.hostname) others
    } "''${pass[@]}"
    else nix run .#remove-node -- ${
      lib.concatMapStringsSep " " (n: lib.escapeShellArg n.hostname) others
    } "''${pass[@]}"; fi
    save_dirty=()
    save_check "$file"
    sed -i 's|^  profile = "cluster";|  profile = "single";|' "$file"
    save "lab: shrink to one machine (profile = \"single\")" "$file"
  '';
}
