# The merge order of nixlab's own order-sensitive NixOS options: several
# files across modules/nixos/{base,cluster,extras,native} write into the
# same `types.lines` option (networking.firewall.extraInputRules, a systemd
# service's `preStart`), and the module system concatenates their text in
# import-graph order, not in the order the files read top to bottom (NixOS's
# module system reverses the collected import tree before merging a plain
# option like `networking.firewall.extraInputRules`, so a file imported
# deeper in the graph - extras/*, under base/node.nix's configuration.nix -
# concatenates before one imported closer to the root - base/networking.nix,
# inlined into configuration.nix itself, concatenates last).
#
# Each writer wraps its definition in `lib.mkOrder bands.<layer>` (+ a small
# offset when two writers share a layer and their relative order matters),
# so that order is explicit text instead of an accident of which directory
# imports which: a later auto-import (catalog v2, a settings module) can
# reorder modules without silently reordering a rendered firewall ruleset or
# preStart script.
#
# The bands below are named for the directory their writers live in, and
# are strictly increasing in the order their text appears today:
{
  # modules/nixos/extras/{nas,power}: the deepest writers in today's import
  # graph (base/node.nix -> base/configuration.nix -> extras/*), so first.
  extras = 100;
  # modules/nixos/cluster/*: one import level up from extras/*.
  cluster = 200;
  # modules/nixos/native/{apps,gateway,vpn,monitoring}: base/node.nix's own
  # direct imports (one level up from configuration.nix's own children).
  native = 300;
  # modules/nixos/base/*: base/configuration.nix's own config (merged in
  # with lib.mkMerge, not a separate `imports` entry), so last.
  base = 400;

  # systemd.tmpfiles.rules, the same idea for a list: its rules are
  # written to /lib/tmpfiles.d/00-nixos.conf in merge order, so a writer
  # moving in the import graph would reorder the file. Each of nixlab's
  # own writers wraps its list in `lib.mkOrder tmpfiles.<layer>`, in the
  # order the file has them today (the deepest writer in the graph first,
  # as above). Every band is below the default priority (1000), so
  # nixlab's rules stay ahead of NixOS's own and of any a lab or a test
  # adds unbanded (both shallower in the graph, so after them already),
  # and above mkBefore's (500), so whatever goes first still does.
  tmpfiles = {
    # A native app's own NixOS module: a catalog entry's native.extra
    # (catalog/<name>.nix, given these bands as its `order` argument),
    # under the app's deferred module (lib/build/mk-nixlab.nix
    # modulesFor), the deepest writer.
    apps = 910;
    # modules/nixos/cluster/*: k3s' own files and directories.
    cluster = 920;
    # modules/nixos/base/*: impermanence's /var/lib/private.
    base = 930;
    # A core service's native module (modules/core/<service>): monitoring's
    # textfile directory.
    services = 940;
    # modules/nixos/native/apps: the native apps' runtime (Podman
    # containers' data and volume directories).
    native = 950;
  };

  # environment.systemPackages, the same again: the list is the system
  # path's (buildEnv's) `paths`, in merge order, so a writer moving in the
  # import graph would change every node's system. Each of nixlab's own
  # writers under modules/nixos/{base,cluster} (base/configuration.nix's
  # imports) wraps its list in `lib.mkOrder packages.<writer>`, in the
  # order the list has them today (configuration.nix's imports, last
  # first: the module system's reversal, above), between mkBefore and the
  # default priority like tmpfiles'. The native apps' own (native/apps,
  # one level up in the graph) comes after these unbanded, as before.
  packages = {
    # modules/nixos/cluster/longhorn-update.nix: Longhorn's gated sync.
    storage = 910;
    # modules/nixos/cluster/leftovers.nix: tidying up after removed apps.
    leftovers = 920;
    # modules/nixos/cluster/backup-safety.nix: the backups' maintenance.
    backups = 930;
    # modules/nixos/cluster/bootstrap: the master's kubectl, helm, the
    # GitOps engine's CLI and nixlab's node commands.
    bootstrap = 940;
    # modules/nixos/cluster/k3s.nix: k3s and what it needs.
    cluster = 950;
    # modules/nixos/base/packages: every node's tools.
    base = 960;
  };
}
