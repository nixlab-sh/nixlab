# What a push to the lab-hosted repository goes through (./native.nix sets
# them as the bare repository's hooks, core.hooksPath):
#
# - pre-receive: a push to main is checked before it's taken, the same
#   checks CI runs for a lab on GitHub (template/.github/workflows/ci.yml,
#   k8s-render.yml): `check` (below) on the pushed tree, at the lowest CPU
#   and disk priority (nice 19, idle I/O) and within
#   gitServer.check.timeoutMinutes (timeout stops its whole process group).
#   A failed or timed-out check refuses the push: main stays where it was,
#   and the nodes never see it. renderedBranch is refused outright (it's
#   written here), and so is deleting main. A push whose settings turn
#   gitServer off is refused until gitRepository has that same commit: the
#   nodes read gitRepository again once they deploy it (tools/ops/remote.nix
#   pushes it there first).
# - post-receive: main taken, what the check made is published: the Secrets
#   it generated committed on top of the push (like the render workflow's
#   commit; `git pull` gets them), then the rendered manifests committed to
#   renderedBranch, which Argo CD or Flux syncs. Plumbing only (commit-tree,
#   update-ref), so neither commit goes through these hooks again.
#
# Pushes are one at a time (a lock beside the repository). The node's RAM
# is the limit: the render evaluates the whole lab (docs: Without GitHub,
# "Memory").
#
# check <work>: the pushed tree is <work>/src; it leaves the render at
# <work>/render (a GC root) and the generated Secrets' paths, one per line,
# in <work>/generated. The VM test gives a stand-in (./native.nix's
# modules.gitServer.check): the hooks around it are the real ones.
{
  lib,
  pkgs,
  nix,
  mainBranch,
  renderedBranch,
  varsFile,
  timeoutMinutes,
  # Who commits the generated Secrets and the render.
  committer,
  check ? null,
}:

let
  nixFlakes = ''nix --extra-experimental-features "nix-command flakes"'';
  # The real check: the leak guard, the generated Secrets, every node's
  # configuration evaluated, the render built.
  realCheck = pkgs.writeShellApplication {
    name = "nixlab-git-check";
    runtimeInputs = [
      nix
      pkgs.git
      pkgs.jq
      pkgs.coreutils
      pkgs.bash
    ];
    text = ''
      work=$1
      src=$work/src
      # Not the pushed repository's (git sets these for its hooks): the
      # scratch one below.
      unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_QUARANTINE_PATH GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
      # The pushed tree as a repository of its own, outside it (path: flakes
      # copy the directory): the leak guard reads its files (git ls-files),
      # and the Secrets the sync adds show up as new files.
      cd "$src"
      export GIT_DIR=$work/scratch.git GIT_WORK_TREE=$src
      git init -q
      git add -A
      git -c user.name=nixlab -c user.email=nixlab@localhost commit -qm pushed
      if [[ -f .githooks/pre-commit ]]; then
        echo "nixlab: the leak guard (no secret in plain text)"
        bash .githooks/pre-commit --all
      fi
      echo "nixlab: the generated Secrets (as CI's render generates them)"
      ${nixFlakes} run "path:$src#secrets" -- sync --generated-only
      git ls-files --others --exclude-standard -- secrets >"$work/generated"
      unset GIT_DIR GIT_WORK_TREE
      system=$(${nixFlakes} eval --raw --impure --expr builtins.currentSystem)
      echo "nixlab: every node's configuration"
      ${nixFlakes} eval --json "path:$src#checks.$system" \
        --apply 'c: builtins.filter (n: builtins.substring 0 5 n == "node-") (builtins.attrNames c)' \
        | jq -r '.[]' | while read -r node; do
          echo "  $node"
          ${nixFlakes} build --no-link "path:$src#checks.$system.$node"
        done
      echo "nixlab: the render"
      ${nixFlakes} build --out-link "$work/render" "path:$src#nixidyEnvs.$system.homelab.environmentPackage"
    '';
  };
  checkBin = if check != null then lib.getExe check else lib.getExe realCheck;

  shared = ''
    main=refs/heads/${mainBranch}
    rendered=refs/heads/${renderedBranch}
    zero=$(git hash-object --stdin </dev/null | tr '0-9a-f' '0')
    pending=$PWD/nixlab-pending
    mkdir -p "$pending"
    # One push at a time, its check and its publishing.
    exec 9>"$pending.lock"
    flock 9
  '';
  runtimeInputs = [
    nix
    pkgs.git
    pkgs.coreutils
    pkgs.findutils
    pkgs.gnutar
    pkgs.gnused
    pkgs.util-linux
  ];

  preReceive = pkgs.writeShellApplication {
    name = "pre-receive";
    inherit runtimeInputs;
    text = ''
      ${shared}
      refuse() {
        echo "nixlab: $*" >&2
        exit 1
      }
      # A check that never finished (a reboot), from a day ago or more.
      find "$pending" -mindepth 1 -maxdepth 1 -mmin +1440 -exec rm -rf {} +
      while read -r old new ref; do
        case $ref in
          "$rendered")
            refuse "${renderedBranch} is this node's render of ${mainBranch}: it's written here, never pushed."
            ;;
          "$main")
            [[ $new != "$zero" ]] || refuse "${mainBranch} can't be deleted: the nodes upgrade from it."
            work=$pending/$new
            rm -rf "$work"
            mkdir -p "$work/src"
            git archive "$new" | tar -x -C "$work/src"
            echo "nixlab: checking ${mainBranch}@''${new:0:7} (from ''${old:0:7}) before taking it: the render and every node's configuration, at most ${toString timeoutMinutes} minutes..." >&2
            status=0
            timeout --kill-after=60 ${toString timeoutMinutes}m nice -n 19 ionice -c 3 ${checkBin} "$work" >&2 || status=$?
            if [[ $status != 0 ]]; then
              rm -rf "$work"
              [[ $status != 124 && $status != 137 ]] || refuse "the check took longer than gitServer.check.timeoutMinutes (${toString timeoutMinutes}): nothing was taken."
              refuse "the check failed (above): nothing was taken. Fix it, commit and push again."
            fi
            echo "nixlab: the check passed." >&2
            # Turning gitServer off: only once gitRepository has it.
            if [[ -f $work/src/${varsFile} ]] && turned=$(${nixFlakes} eval --impure --raw --expr \
              "let v = import $work/src/${varsFile}; in if (v.gitServer or { }).enable or false then \"\" else v.gitRepository or \"-\"" 2>/dev/null) \
              && [[ -n $turned ]]; then
              [[ $turned != - ]] || { rm -rf "$work"; refuse "this push turns gitServer off without a gitRepository to go back to: set it."; }
              have=$(timeout 60 git ls-remote "$turned" refs/heads/${mainBranch} 2>/dev/null | cut -f1) || have=""
              if [[ $have != "$new" ]]; then
                rm -rf "$work"
                refuse "this push turns gitServer off: the nodes then read $turned, which doesn't have it yet. Push it there first, then here (any nixlab command offers to do both)."
              fi
            fi
            ;;
        esac
      done
    '';
  };

  postReceive = pkgs.writeShellApplication {
    name = "post-receive";
    inherit runtimeInputs;
    text = ''
      ${shared}
      export GIT_AUTHOR_NAME=${lib.escapeShellArg committer.name} GIT_AUTHOR_EMAIL=${lib.escapeShellArg committer.email}
      export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
      while read -r _ new ref; do
        [[ $ref == "$main" && $new != "$zero" ]] || continue
        work=$pending/$new
        if [[ ! -d $work ]]; then
          echo "nixlab: no check result for ''${new:0:7}: nothing rendered. Push again." >&2
          continue
        fi
        tmp=$(mktemp -d)
        head=$new
        # The Secrets the check generated, committed on top of the push.
        if [[ -s $work/generated ]]; then
          export GIT_INDEX_FILE=$tmp/secrets-index
          git read-tree "$new"
          while IFS= read -r f; do
            blob=$(git hash-object -w -- "$work/src/$f")
            git update-index --add --cacheinfo "100644,$blob,$f"
          done <"$work/generated"
          tree=$(git write-tree)
          unset GIT_INDEX_FILE
          names=$(sed 's|^secrets/k8s/||; s|\.yaml$||' "$work/generated" | paste -sd ' ' -)
          head=$(git commit-tree "$tree" -p "$new" -m "chore(secrets): generate $names")
          git update-ref "$main" "$head" "$new"
          echo "nixlab: generated Secrets committed on top of your push (''${head:0:7}): git pull to get them." >&2
        fi
        # The render, committed to renderedBranch (its own history).
        mkdir "$tmp/stage"
        cp -rL --no-preserve=mode "$work/render/." "$tmp/stage/"
        printf '# %s\n\nGenerated Kubernetes manifests. Do not edit by hand: the lab-hosted\nrepository renders them from ${mainBranch} on every push. Argo CD or Flux syncs from here.\n' ${renderedBranch} >"$tmp/stage/README.md"
        export GIT_INDEX_FILE=$tmp/render-index
        git --work-tree="$tmp/stage" add -A
        tree=$(git write-tree)
        unset GIT_INDEX_FILE
        parent=$(git rev-parse -q --verify "$rendered" || true)
        parents=()
        old=()
        if [[ -n $parent ]]; then
          parents=(-p "$parent")
          old=("$parent")
        fi
        if [[ -n $parent && $(git rev-parse "$parent^{tree}") == "$tree" ]]; then
          echo "nixlab: rendered manifests unchanged." >&2
        else
          commit=$(git commit-tree "$tree" "''${parents[@]}" -m "render: ${mainBranch}@''${head:0:7}")
          git update-ref "$rendered" "$commit" "''${old[@]}"
          echo "nixlab: rendered into ${renderedBranch} (''${commit:0:7}): the cluster syncs it." >&2
        fi
        rm -rf "$tmp" "$work"
      done
    '';
  };
in
{
  inherit preReceive postReceive realCheck;
  # core.hooksPath.
  dir = pkgs.runCommand "nixlab-git-hooks" { } ''
    mkdir -p $out
    ln -s ${lib.getExe preReceive} $out/pre-receive
    ln -s ${lib.getExe postReceive} $out/post-receive
  '';
}
