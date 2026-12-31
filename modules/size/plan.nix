# The lab's size as vars.nix declares it (docs/adding-nodes.md): what the
# lab runs on its way there, and what holds it in place. Pure: the typed
# settings and the catalog's apps in, plain data out. mkNixlab
# (lib/build/mk-nixlab.nix) evaluates the lab through it; the size
# controller (./nixos.nix), nixlab status, nixlab doctor and the grow and
# shrink helpers read what it says.
#
# Growing needs no step of its own: profile = "cluster", Kubernetes on and
# a new node in vars.nix, and k3s starts on the machine you have, the new
# one joins it once installed, and each app moves through its runtime
# handover (modules/apps/handover).
#
# Shrinking to one machine is one push too: vars.nix as it ends (profile =
# "single", Kubernetes off, one node) and kubernetes.retire = true, the one
# line saying it was a cluster. The apps' data is still on Kubernetes, and
# only Kubernetes can hand it back, which the build can't see. So while
# that line is there (and only then: a lab that never was a cluster, or
# finished shrinking, builds nothing of it) the lab is built twice: as written (the node's system, phase "final"), and as its
# transition (a specialisation of it, size-transition), the same lab as a
# cluster with k3s on:
#   shrinking  every app runs natively (kubernetes.runsApps = false), its
#              data handed back. The node picks one of the two from its
#              live state (./nixos.nix): while k3s still holds the cluster,
#              the transition; once every takeover is done and the
#              machines that left are drained out, the lab as written, k3s
#              off;
#   held       something can't come along (holds, below): the nodes run
#              the transition with the apps where they are, nothing moved,
#              and nixlab status and doctor say why.
# CI renders the transition (the cluster GitOps still syncs while k3s
# holds it).
# Every other lab is "steady".
{ lib }:

let
  list = lib.concatStringsSep ", ";
in
rec {
  # vars.nix (typed) shrinks a cluster to one machine: kubernetes.retire,
  # Kubernetes off, one node.
  shrinkable =
    v: v.kubernetes.retire && !v.kubernetes.enable && lib.length (lib.attrNames v.nodes) == 1;

  # kubernetes.retire where it means nothing: a mistake.
  retireErrors =
    v:
    lib.optional
      (v.kubernetes.retire && (v.kubernetes.enable || lib.length (lib.attrNames v.nodes) != 1))
      "kubernetes.retire = true is for shrinking a cluster to one machine: with kubernetes.enable = false and one node in nodes (docs/adding-nodes.md). Remove it otherwise.";

  # vars.nix (as written) as its transition: a cluster with k3s on; the
  # apps natively, or where they are (stay).
  during =
    vars: stay:
    lib.recursiveUpdate vars {
      profile = "cluster";
      kubernetes = {
        enable = true;
        runsApps = stay;
        retire = false;
      };
    };

  # The apps whose data the shrink hands back to their node: natively there
  # (placement, of the lab while it shrinks), with a handover, a volume with
  # a native side, and not starting fresh.
  movers =
    { vars, catalogApps }:
    lib.filter (
      n:
      catalogApps.placement.${n}.runtime == "native"
      && catalogApps.handover ? ${n}
      && !(lib.defaultTo false (vars.apps.${n}.fresh or null))
      && lib.any (v: (v.native or null) != null) (lib.attrValues catalogApps.handover.${n}.volumes)
    ) (lib.attrNames catalogApps.placement);

  # What holds a shrink in place, each a sentence saying why and what to
  # do ([ ]: it goes ahead). vars, catalogApps: the lab while it shrinks
  # (kubernetes.runsApps = false); first: its first master.
  holds =
    {
      vars,
      catalogApps,
      first,
    }:
    let
      d = vars._nixlab.derived;
      transport = vars.backups.apps.enable && d.backups.appsRepository != null;
      placed = catalogApps.placement;
      # Still on Kubernetes with runsApps off: set to, or only able to.
      onKube = lib.filter (n: placed.${n}.runtime == "kubernetes") (lib.attrNames placed);
      pinned = lib.filter (n: (vars.apps.${n}.runtime or null) == "kubernetes") onKube;
      kubeOnly = lib.subtractLists pinned onKube;
      moving = movers { inherit vars catalogApps; };
      stuck = lib.filter (n: !catalogApps.handover.${n}.move.enable) moving;
    in
    lib.optional (pinned != [ ])
      "These apps are set to run on Kubernetes: ${list pinned}. Leave apps.<name>.runtime unset (or \"native\"), or turn them off."
    ++
      lib.optional (kubeOnly != [ ])
        "These apps can't run without Kubernetes: ${list kubeOnly}. Turn them off (apps.<name>.enable = false)."
    ++
      lib.optional (moving != [ ] && !transport)
        "These apps keep data on Kubernetes: ${list moving}. It comes back through their per-app backups on S3, which are off: turn them on (backups.apps.enable, backups.target = \"s3://...\": docs/backups.md#per-app-backups)."
    ++
      lib.optional (stuck != [ ])
        "These apps can't take their data off Kubernetes: ${
          lib.concatMapStringsSep "; " (n: "${n} (${catalogApps.handover.${n}.move.reason})") stuck
        }. Start them fresh natively (apps.<name>.fresh = true), or turn them off."
    ++ lib.optional (
      first != null && (first.address or null) == null
    ) "On its own, ${first.hostname} is reached at its fixed address: set nodes.<name>.address for it.";
}
