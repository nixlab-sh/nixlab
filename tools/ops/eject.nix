# nixlab eject <dir> [--dry-run]: your lab as a NixOS flake without nixlab
# (docs/eject.md), the "no lock-in" way out. Writes, into a new directory:
# - flake.nix: nixlab's own inputs (nixpkgs, sops-nix, disko, ...) and
#   yours, at exactly the revisions your flake.lock has them (flake.lock:
#   yours, with nixlab's node taken out and its inputs moved up), and one
#   nixosConfigurations.<node> per node, from
# - platform/: a copy of nixlab's source at the release your lab runs
#   (lib/build/eject-platform.nix: what the machines are built from), so
#   the machines build exactly as before, with no nixlab flake input. Not
#   plain NixOS modules: nixlab's own, readable and editable, under your
#   control from now on;
# - your repository's tracked files (vars.nix, hosts/, apps/, secrets.yaml,
#   secrets/k8s/, .sops.yaml, ...), still encrypted: never decrypted, never
#   printed. Refused when one of them isn't (a secrets file without SOPS'
#   metadata, a private or age secret key in plain text). What only made
#   sense with nixlab (leftOut, below) stays behind;
# - with Kubernetes: manifests/, the rendered manifests (the render CI
#   pushes for Argo CD, nixlab render), as plain YAML;
# - README.md: what each file is, how to deploy, where each app's data and
#   backups are and how to restore them with plain restic, where the
#   secrets are and how to open them with plain sops, and what stops working.
# Refuses an existing non-empty directory. --dry-run: says what it would
# write, writes nothing.
# NIXLAB_PLATFORM_SRC (nixlab's source; default: your flake.lock's, through
# nix flake archive), NIXLAB_RENDER (the render; default: nix build) and
# NIXLAB_APPS_DATA: the tests' stand-ins.
{
  pkgs,
  lib,
  nixlab,
  vars,
  mkTool,
  secretsPath,
  appsData ? null,
  secretsData ? null,
  ...
}:

let
  d = vars._nixlab.derived;
  kube = vars.kubernetes.enable;
  platformPaths = import ../../lib/build/eject-platform.nix;
  # Your repository's files that stay behind, and why (the README lists them).
  leftOut = {
    "flake.nix" = "replaced by the new one: it took nixlab as its input";
    "flake.lock" = "replaced by the new one: the same revisions, without nixlab";
    "renovate.json5" = "nixlab's Renovate preset, which follows nixlab's releases";
    ".github" = "nixlab's CI workflows (render, update, Renovate): they run nixlab's commands";
    "AGENTS.md" = "instructions for AI agents about nixlab's commands";
    "CLAUDE.md" = "instructions for AI agents about nixlab's commands";
  };
  # The input your flake takes nixlab as (template/flake.nix).
  input = "nixlab";
  # restic's own variables, each with the value of your secrets that holds
  # it and where (secretsData: the render's): `name|file|key`, file "@nodes"
  # being secrets.yaml.
  resticEnv = [
    "RESTIC_PASSWORD"
    "AWS_ACCESS_KEY_ID"
    "AWS_SECRET_ACCESS_KEY"
  ];
  # (One value per variable.)
  credentials = lib.attrValues (lib.listToAttrs (map (c: lib.nameValuePair c.env c) credentialUses));
  credentialUses =
    if secretsData == null then
      [ ]
    else
      lib.concatLists (
        lib.mapAttrsToList (
          name: v:
          map (u: {
            env = u.key;
            inherit name;
            inherit (u) file;
          }) (lib.take 1 (lib.filter (u: lib.elem u.key resticEnv) v.uses))
        ) secretsData.values
      );
  nodes = lib.mapAttrsToList (name: n: {
    inherit name;
    inherit (n) hostname;
    address = nixlab.nodes.sshAddress n;
  }) vars.nodes;
  # The README's parts that follow from your settings.
  readme = lib.mapAttrs (n: pkgs.writeText "eject-readme-${n}.md") {
    files = ''
      # My homelab, ejected

      This repository builds your machines without nixlab: no nixlab flake input, no nixlab command. It was made by `nixlab eject` from your nixlab lab, and builds the same machines.

      ## What each file is

      | File | What it is |
      |---|---|
      | `flake.nix` | One `nixosConfigurations.<node>` per node. Its inputs (nixpkgs, sops-nix, disko, impermanence, ...) are pinned in `flake.lock` to the same revisions your lab had. |
      | `flake.lock` | Your lab's lock, without nixlab: `nix flake update` updates nixpkgs and the rest as usual. |
      | `platform/` | The source your machines were built from: a copy of nixlab's modules and library (MIT, `platform/LICENSE`). Not plain NixOS options: the same modules as before, now yours to read and change. |
      | `vars.nix`, `hosts/`, `apps/`, `catalog/`, `pins/` | Your settings, your machines' hardware and disks, your apps, as before (those you had). |
      | `secrets.yaml`, `secrets/`, `.sops.yaml` | Your secrets, still encrypted with SOPS for the same age keys. |
    ''
    + lib.optionalString kube ''
      | `manifests/` | The Kubernetes manifests as rendered at the eject, plain YAML: what Argo CD (or Flux) syncs. |
    '';
    data = ''

      ## Deploying

      Build and switch a running node (by its name in `vars.nix`'s `nodes`):

      ```sh
      ${
        lib.concatMapStrings (
          n: "nixos-rebuild switch --flake .#${n.name} --target-host ${vars.username}@${n.address} --sudo\n"
        ) nodes
      }```

      `nix flake check` evaluates every node. A new machine: [nixos-anywhere](https://github.com/nix-community/nixos-anywhere) (`nix run github:nix-community/nixos-anywhere -- --flake .#<node> root@<address>`), then put the age key on it (below) before its first boot. `nix develop` has sops, age, restic and nixos-rebuild.

      The nodes' nightly upgrade (and continuous deploys, if you had them) keep building your repository's `main` (`${vars._nixlab.derived.gitRepository}`): push this repository there and they build it from now on, or turn `autoUpgrade` off in `vars.nix`.
    ''
    + lib.optionalString kube ''

      ## Kubernetes

      `manifests/` is the render as it was. To render again after a change: `nix build .#nixidyEnvs.x86_64-linux.homelab.environmentPackage` (into `./result`), then commit its contents to `${vars.renderedBranch}`, the branch Argo CD (or Flux) syncs from. nixlab's CI workflow did that on every push; it isn't carried over.
    ''
    + ''

      ## Your data

      Each app's data is where it was: nothing moved.

    '';
    secrets =
      (
        if d.backups.appsRepository == null then
          ''

            ## Your backups

            Per-app backups weren't going to S3 (`backups.apps`), so there are no restic repositories to point at. Longhorn's own backups, if you had them, restore through Longhorn's UI as before.
          ''
        else
          let
            r = d.backups.appsRepository;
            extract =
              c:
              if c.file == "@nodes" then
                "'[\"${c.name}\"]' ${secretsPath}"
              else
                "'[\"stringData\"][\"${c.env}\"]' secrets/k8s/${c.file}.yaml";
          in
          ''

            ## Your backups

            Every backed-up volume has its own restic repository (per-app backups), encrypted, under

                ${r.base}/<namespace>-<claim>

            (a native app's: `<namespace>-<name>-<path as name>`; list them with your S3 provider's tools). They restore with plain [restic](https://restic.net), no nixlab: restic's password and the S3 keys are in your secrets (sops, below). Stop the app first, then restore into its data directory (above); each snapshot holds the volume's contents at its root:

            ```sh
            ${
              lib.concatMapStrings (c: "export ${c.env}=\"$(sops -d --extract ${extract c})\"\n") credentials
            }export AWS_DEFAULT_REGION=${r.region}
            restic -r ${r.base}/<repository> snapshots
            restic -r ${r.base}/<repository> restore latest --target <the app's data directory>
            ```
          ''
      )
      + ''

        ## Your secrets

        `secrets.yaml` (the nodes') and `secrets/k8s/` (the cluster's) stay encrypted with [SOPS](https://github.com/getsops/sops) for the age keys in `.sops.yaml`, as before; this eject decrypted nothing. They open with plain sops and your age key:

        ```sh
        sops secrets.yaml                             # edit
        sops -d --extract '["<name>"]' secrets.yaml   # one value
        ```

      '';
    leaving = ''

      ## What stops working

      - The `nixlab` command on your workstation (`start`, `install`, `add-node`, `secrets`, `backup`, `restore`, `import`, `status`, `upgrade`, ...): use nixos-rebuild, sops and restic directly, as above. The nodes' own commands come with their configuration and keep working.
      - nixlab's updates: new releases, catalog entries' updates, the Renovate preset and its weekly update job. `nix flake update` still updates nixpkgs and the other inputs; `platform/` changes only when you change it.
      - Moving an app between Kubernetes and native (the runtime switch's handovers), growing or shrinking the cluster: nixlab's commands did those steps.
      - nixlab's CI: the render pushed for Argo CD, the secrets it generated, the checks.

      ## Left behind

      These files of your lab aren't here:

      ${lib.concatStrings (lib.mapAttrsToList (n: why: "- `${n}`: ${why}\n") leftOut)}'';
  };
  e = lib.escapeShellArg;
in
mkTool {
  name = "eject";
  runtimeInputs = with pkgs; [
    coreutils
    findutils
    gnugrep
    gnused
    git
    jq
  ];
  text = ''
    usage() { echo "usage: nixlab eject <dir> [--dry-run]" >&2; exit 2; }
    dry=0 out=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -n|--dry-run) dry=1; shift ;;
        -*) usage ;;
        *) [[ -z "$out" ]] || usage; out=$1; shift ;;
      esac
    done
    [[ -n "$out" ]] || usage
    die() { echo "$1" >&2; exit 1; }
    # Relative to where you ran it.
    [[ $out == /* ]] || out=$NIXLAB_CALLER_DIR/$out
    if [[ -e "$out" ]] && { [[ ! -d "$out" ]] || [[ -n "$(ls -A "$out")" ]]; }; then
      die "$out already exists and isn't empty: give eject a new (or empty) directory."
    fi
    [[ -f flake.lock ]] || die "No flake.lock here: run nix flake lock first (eject pins every input to it)."
    jq -e --arg in ${e input} '.nodes[.root].inputs[$in] | type == "string"' flake.lock >/dev/null \
      || die "flake.lock has no input ${input}: eject takes nixlab's revisions from it."
    git rev-parse --git-dir >/dev/null 2>&1 || die "This isn't a git repository: eject copies the files git tracks (the ones your flake sees)."

    # Your tracked files, but those that stay behind.
    mapfile -d "" -t tracked < <(git ls-files -z)
    files=()
    for f in "''${tracked[@]}"; do
      [[ -e "$f" ]] || continue
      case "$f" in
        ${lib.concatMapStringsSep "|" (n: "${e n}|${e n}/*") (lib.attrNames leftOut)}) ;;
        *) files+=("$f") ;;
      esac
    done

    # Nothing decrypted leaves: every secrets file still SOPS-encrypted, and
    # no key in plain text anywhere (the leak guard's patterns, .githooks).
    bad=()
    for f in "''${files[@]}"; do
      case "$f" in
        ${e secretsPath}|secrets/*.yaml)
          grep -q '^sops:' "$f" || bad+=("$f: not SOPS-encrypted") ;;
      esac
      if grep -qE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$f" 2>/dev/null; then bad+=("$f: a private key in plain text"); fi
      if grep -q "AGE-SECRET-KEY-$((0 + 1))" "$f" 2>/dev/null; then bad+=("$f: an age secret key in plain text"); fi
    done
    if [[ ''${#bad[@]} -gt 0 ]]; then
      echo "Refusing to eject: these would leave unencrypted (encrypt them with sops, or take them out of git, first):" >&2
      printf '  %s\n' "''${bad[@]}" >&2
      exit 1
    fi

    # The lock, without nixlab: its inputs moved up to yours (a "follows" of
    # yours or nixlab's, a path through it, shortened), yours of the same
    # name replaced by nixlab's (that's what built your machines).
    lock=$(jq --arg in ${e input} '
      def strip: if type == "array" and length > 0 and .[0] == $in then .[1:] else . end;
      def resolve($nodes; $root): reduce .[] as $s ($root;
        $nodes[.].inputs[$s] as $x | if ($x | type) == "array" then ($x | resolve($nodes; $root)) else $x end);
      .root as $root
      | .nodes[$root].inputs[$in] as $p
      | .nodes |= map_values(if .inputs then .inputs |= map_values(strip) else . end)
      | .nodes as $nodes
      | ($nodes[$root].inputs | del(.[$in])) as $yours
      | ($nodes[$p].inputs // {}) as $its
      | ($nodes | .[$root].inputs = ($yours + ($its | map_values(select(type == "string"))))) as $tmp
      | .nodes[$root].inputs = ($yours + ($its | with_entries(select(.value != [])) | map_values(if type == "array" then resolve($tmp; $root) else . end)))
      | del(.nodes[$p])
    ' flake.lock)
    replaced=$(jq -r --arg in ${e input} '.nodes[.root].inputs as $r | .nodes[$r[$in]].inputs // {} | keys[] | select(. as $k | $r | has($k))' flake.lock)

    # flake.nix's inputs, each as the lock has it (its original reference and
    # its follows), so the lock above stays valid as it is.
    inputs=$(jq -r '
      def q: tojson;
      def ref: . as $o
        | [if .dir then "dir=\(.dir)" else empty end] as $dir
        | if .type == "github" or .type == "gitlab" or .type == "sourcehut" then
            "\(.type):\(.owner)/\(.repo)" + (if .ref then "/\(.ref)" elif .rev then "/\(.rev)" else "" end)
            + ([if .host then "host=\(.host)" else empty end] + $dir | if length > 0 then "?" + join("&") else "" end)
          elif .type == "git" or .type == "hg" then
            "\(.type)+\(.url)" + ([if .ref then "ref=\(.ref)" else empty end, if .rev then "rev=\(.rev)" else empty end,
              if .submodules then "submodules=1" else empty end] + $dir | if length > 0 then "?" + join("&") else "" end)
          elif .type == "tarball" then .url
          elif .type == "file" then "file+\(.url)"
          elif .type == "path" then "path:\(.path)"
          elif .type == "indirect" then .id + (if .ref then "/\(.ref)" else "" end)
          else error("an input of type \(.type) eject cannot write: \($o)") end;
      .root as $root | .nodes as $nodes
      | $nodes[$root].inputs | to_entries[] | .key as $name | $nodes[.value] as $n
      | ($n.inputs // {} | to_entries
          | map(select((.value | type) == "array" and (.value == [] or .value[0] != $name)))) as $follows
      | if ($follows | length) == 0 and ($n.flake != false) then
          "    \($name).url = \($n.original | ref | q);"
        else
          "    \($name) = {\n      url = \($n.original | ref | q);\n"
          + (if ($n.flake != false) then "" else "      flake = false;\n" end)
          + ($follows | map("      inputs.\(.key).follows = \(.value | join("/") | q);\n") | join(""))
          + "    };"
        end
    ' <<<"$lock")

    # nixlab's source, at the revision your lock has.
    platform=''${NIXLAB_PLATFORM_SRC:-}
    if [[ -z "$platform" ]]; then
      platform=$(nix flake archive --json --dry-run 2>/dev/null | jq -r --arg in ${e input} '.inputs[$in].path // empty') \
        || die "Couldn't fetch nixlab's source (nix flake archive): are you online?"
      [[ -n "$platform" ]] || die "nix flake archive doesn't name the ${input} input's source."
    fi
    rev=$(jq -r --arg in ${e input} '.nodes[.nodes[.root].inputs[$in]] | (.original.ref // empty), (.locked.rev // "?")' flake.lock | paste -sd' ' -)

    # Did your flake.nix give mkFlake more than src = ./.? Then those are
    # yours to carry over (ejected.nix takes the same arguments).
    extra=1
    [[ $(tr -d ' \t\n' <flake.nix) != *'mkFlake{src=./.;}'* ]] || extra=0

    if [[ $dry == 1 ]]; then
      echo "Would write $out (nothing written: --dry-run):"
      echo "  flake.nix, flake.lock: these inputs, at your flake.lock's revisions, without nixlab:"
      printf '%s\n' "$inputs" | sed 's/^/    /'
      echo "  platform/: nixlab's source ($rev): ${lib.concatStringsSep ", " platformPaths}"
      echo "  your files (still encrypted): ''${#files[@]}, but ${lib.concatStringsSep ", " (lib.attrNames leftOut)}"
      ${lib.optionalString kube ''echo "  manifests/: the rendered Kubernetes manifests (nixlab render)"''}
      echo "  README.md: deploying, your data and backups, your secrets, what stops working"
      [[ -z "$replaced" ]] || echo "  (your inputs $(paste -sd' ' - <<<"$replaced") would become nixlab's of the same name)"
      [[ $extra == 0 ]] || echo "  (your flake.nix passes mkFlake more than src = ./.: carry those options over to the new flake.nix)"
      exit 0
    fi

    ${lib.optionalString kube ''
      render=''${NIXLAB_RENDER:-}
      if [[ -z "$render" ]]; then
        echo "Rendering the Kubernetes manifests (nixlab render)..."
        render=$(nix build --no-link --print-out-paths .#nixidyEnvs.x86_64-linux.homelab.environmentPackage) \
          || die "Couldn't render the manifests: nixlab doctor says why."
      fi
    ''}

    umask 077
    mkdir -p "$out"
    # Your files, as they are.
    for f in "''${files[@]}"; do
      mkdir -p "$out/$(dirname "$f")"
      cp -P "$f" "$out/$f"
    done
    printf '%s\n' "$lock" >"$out/flake.lock"
    # nixlab's source.
    mkdir -p "$out/platform"
    for p in ${lib.escapeShellArgs platformPaths}; do
      [[ -e "$platform/$p" ]] || die "nixlab's source ($platform) has no $p."
      mkdir -p "$out/platform/$(dirname "$p")"
      cp -rL "$platform/$p" "$out/platform/$p"
    done
    chmod -R u+w "$out/platform"
    ${lib.optionalString kube ''
      cp -rL "$render" "$out/manifests"
      chmod -R u+w "$out/manifests"
    ''}

    cat >"$out/flake.nix" <<EOF
    # Your homelab's machines, as plain NixOS configurations: one
    # nixosConfigurations.<node> per node. README.md says how to deploy them.
    {
      description = "My homelab";

      inputs = {
    $inputs
      };

      # Built from platform/ (the source they were built from before) with your
      # vars.nix, hosts/, apps/ and secrets. Your own NixOS modules for every
      # node: { src = ./.; extraNixosModules = [ ./my-module.nix ]; }
      outputs =
        inputs:
        import ./platform/lib/build/ejected.nix { inherit inputs; } {
          src = ./.;
        };
    }
    EOF

    # The README: its parts from your settings (readme, above), and what
    # only this run knows.
    age_key=''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}
    data=''${NIXLAB_APPS_DATA:-${
      if appsData == null then "" else pkgs.writeText "nixlab-apps.json" (builtins.toJSON appsData)
    }}
    {
      cat ${readme.files}
      echo
      echo "Made from nixlab $rev."
      cat ${readme.data}
      if [[ -n "$data" ]]; then
        jq -r '
          (.native // {} | to_entries[] | .value as $a
            | "- **\(.key)** (natively, on \($a.node)): "
              + ((($a.nativeDirs // {}) | to_entries | map("`\(.value)`")) as $d
                 | if ($d | length) > 0 then $d else ($a.state // [] | map("`\(.)`")) end | join(", ")
                 | if . == "" then "no state" else . end)),
          (.kubernetes // {} | to_entries[] | .value as $a
            | "- **\(.key)** (on Kubernetes, namespace `\($a.namespace)`): "
              + ($a.volumes | map("claim `\(.claim)` (at `\(.path)`)") | join(", ")))
        ' "$data"
      else
        echo "- (No list of your apps' volumes: ejected outside your lab's repository.)"
      fi
      cat ${readme.secrets}
      echo "Your age key: \`$age_key\` (or wherever SOPS_AGE_KEY_FILE points). Each node has a copy, where its sops-nix reads it: \`nix eval --raw .#nixosConfigurations.<node>.config.sops.age.keyFile\`. Keep a copy off your machines: without it, neither the secrets nor the backups (their restic password is one of them) open again."
      cat ${readme.leaving}
      if [[ -n "$replaced" ]]; then
        echo
        echo "Your flake's inputs $(paste -sd' ' - <<<"$replaced" | sed 's/ /, /g') are nixlab's now: those built your machines."
      fi
      if [[ $extra == 1 ]]; then
        echo
        echo "Your flake.nix gave nixlab's mkFlake more than \`src = ./.\` (extra modules, apps, ...): give the same options to the call in \`flake.nix\`, next to \`src\`."
      fi
    } >"$out/README.md"

    echo "Ejected into $out: flake.nix, platform/, your files (still encrypted)${lib.optionalString kube ", manifests/"} and README.md."
    [[ $extra == 0 ]] || echo "Your flake.nix gave mkFlake more than src = ./.: carry those options over (README.md, Left behind)."
    echo "Next: cd $out && git init && git add -A && nix flake check, then README.md's Deploying."
  '';
}
