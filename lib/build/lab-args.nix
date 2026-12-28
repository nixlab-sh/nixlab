# A homelab repo's files as mkNixlab's arguments: vars.nix, secrets.yaml,
# secrets/k8s/, hosts/<hostname>/hardware-configuration.nix, apps/, pins/
# and catalog/ from `src`; each can be overridden. mkFlake (mk-flake.nix)
# and an ejected lab's flake (ejected.nix, `nixlab eject`) both read a repo
# through it, so the two can't disagree about where a file is. varsFile is
# returned too (the tools edit it), the rest is mkNixlab's.
{
  src,
  varsFile ? "vars.nix",
  vars ? import (src + "/${varsFile}"),
  secretsFile ? src + "/secrets.yaml",
  # Kubernetes Secrets, SOPS-encrypted manifests: <dir>/<namespace>/<name>.yaml
  secretsDir ? src + "/secrets/k8s",
  appsDir ? src + "/apps",
  # Your pins (docs/adding-charts.md): images, Helm charts and releases in
  # pins/default.nix, their hashes in pins/lock.json (`nix run .#fix`).
  pinsDir ? (if builtins.pathExists (src + "/pins/default.nix") then src + "/pins" else null),
  # Before pins/: Helm charts, one pinned file each (`nix run .#fix` moves
  # them into pins/default.nix).
  chartsDir ? (if builtins.pathExists (src + "/charts") then src + "/charts" else null),
  # Catalog entries of your own, one <name>.nix each (docs/catalog-entries.md),
  # over nixlab's of the same name: a directory, or an attrset of entries.
  extraCatalog ? (if builtins.pathExists (src + "/catalog") then src + "/catalog" else null),
  hardwareConfig ? hostname: src + "/hosts/${hostname}/hardware-configuration.nix",
  extraNixosModules ? [ ], # more NixOS modules for every node
  extraAppModules ? [ ], # more nixidy app modules (or override nixlab's)
  extraVarsModules ? [ ], # settings of your own for vars.nix (options), read in apps/ as userVars.<name>
  allowUnencryptedSecrets ? false, # tests only: render plaintext Kubernetes Secrets
  extraSecrets ? [ ],
  # more Kubernetes Secrets (secretsDir/<namespace>/<secretName>.yaml):
  #   [ { namespace; secretName; secretKey; } ]
}:

{
  inherit
    varsFile
    vars
    secretsFile
    secretsDir
    appsDir
    pinsDir
    chartsDir
    extraCatalog
    hardwareConfig
    extraNixosModules
    extraAppModules
    extraVarsModules
    allowUnencryptedSecrets
    extraSecrets
    ;
}
