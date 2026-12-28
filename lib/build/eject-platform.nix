# What `nixlab eject` copies of nixlab's source into an ejected lab
# (platform/), relative to nixlab's root: everything mk-nixlab.nix and
# ejected.nix read to build the machines and the render, and the licence.
# tests/unit/eject.nix evaluates a lab from exactly these, so a file the
# machines need and this list misses fails there, not in a user's ejected lab.
[
  "LICENSE"
  "catalog"
  "lib"
  "modules"
  "pins"
  # The nodes' own `nixlab` command (modules/nixos/cluster/bootstrap/packages.nix).
  "tools/cli.nix"
]
