# What a push to main of the lab-hosted repository goes through, after it's
# taken (Forgejo Actions: ./workflow.nix runs `nixlab-lab-check <repository
# URL> <commit>` on the node's runner, ./native.nix; never inside the push
# itself). The same steps CI runs for a lab on GitHub
# (template/.github/workflows/ci.yml, k8s-render.yml):
#
# 1. `check` (below) on a clone of the commit, within
#    gitServer.check.timeoutMinutes (timeout stops its whole process group;
#    the runner itself runs niced, at idle I/O priority and under a memory
#    limit: ./native.nix);
# 2. a commit whose settings turn gitServer off goes no further until
#    gitRepository has it too: the nodes read gitRepository again once
#    they deploy it (tools/ops/remote.nix pushes it there first);
# 3. on success: the Secrets the check generated committed on top of the
#    push (like the render workflow's commit; `git pull` gets them), the
#    rendered manifests committed to renderedBranch (which Argo CD or Flux
#    syncs), and the commit put on candidateBranch, which nixlab-git-sign
#    signs onto checkedBranch (./native.nix, ./verified.nix: what the nodes
#    upgrade from). A failing commit moves neither: the nodes and the
#    cluster stay on the last good one.
#
# A commit that main has already moved past is left alone (the newer
# push's own run checks that one). The runner runs one job at a time.
#
# A push to another branch (fixBranches: Renovate's, gitServer.renovate)
# is checked the same way, and publishes nothing: its commit status is
# what Renovate waits for before it merges one that may merge by itself.
# First, what follows from its pins (`nix run .#fix`: pins/lock.json's
# hashes, as renovate-fix.yml writes them on GitHub) is committed and
# pushed to it, when anything does: that push's own run checks it.
#
# check <work>: the commit's tree is <work>/src (a git clone); it leaves
# the render at <work>/render and the generated Secrets' paths, one per
# line, in <work>/generated. The VM test gives a stand-in
# (modules.gitServer.check): the steps around it are the real ones.
{
  lib,
  pkgs,
  nix,
  mainBranch,
  renderedBranch,
  # Where a commit that passed goes, for nixlab-git-sign to sign onto the
  # checked branch (./native.nix).
  candidateBranch,
  varsFile,
  timeoutMinutes,
  # Who commits the generated Secrets and the render.
  committer,
  check ? null,
  # Renovate's branch prefix (or null: main only).
  fixBranches ? null,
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
      cd "$work/src"
      if [[ -f .githooks/pre-commit ]]; then
        echo "nixlab: the leak guard (no secret in plain text)"
        bash .githooks/pre-commit --all
      fi
      echo "nixlab: the generated Secrets (as CI's render generates them)"
      ${nixFlakes} run "path:$PWD#secrets" -- sync --generated-only
      git ls-files --others --exclude-standard -- secrets >"$work/generated"
      system=$(${nixFlakes} eval --raw --impure --expr builtins.currentSystem)
      echo "nixlab: every node's configuration"
      ${nixFlakes} eval --json "path:$PWD#checks.$system" \
        --apply 'c: builtins.filter (n: builtins.substring 0 5 n == "node-") (builtins.attrNames c)' \
        | jq -r '.[]' | while read -r node; do
          echo "  $node"
          ${nixFlakes} build --no-link "path:$PWD#checks.$system.$node"
        done
      echo "nixlab: the render"
      ${nixFlakes} build --out-link "$work/render" "path:$PWD#nixidyEnvs.$system.homelab.environmentPackage"
    '';
  };
  checkBin = if check != null then lib.getExe check else lib.getExe realCheck;
in
{
  inherit realCheck;
  run = pkgs.writeShellApplication {
    name = "nixlab-lab-check";
    runtimeInputs = [
      nix
      pkgs.git
      pkgs.coreutils
      pkgs.gnused
      pkgs.util-linux
    ];
    text = ''
      repo=$1
      sha=$2
      branch=''${3:-${mainBranch}}
      fail() {
        echo "nixlab: $*" >&2
        exit 1
      }
      work=$(mktemp -d)
      trap 'rm -rf "$work"' EXIT
      git clone -q "$repo" "$work/src"
      cd "$work/src"
      git checkout -q "$sha"
      export GIT_AUTHOR_NAME=${lib.escapeShellArg committer.name} GIT_AUTHOR_EMAIL=${lib.escapeShellArg committer.email}
      export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
      now=$(git ls-remote origin "refs/heads/$branch" | cut -f1)
      if [[ $now != "$sha" ]]; then
        echo "nixlab: $branch moved on to ''${now:0:7}: its own run checks that one."
        exit 0
      fi
      ${lib.optionalString (fixBranches != null) ''
        if [[ $branch != ${mainBranch} ]]; then
          [[ $branch == ${lib.escapeShellArg fixBranches}* ]] || fail "$branch: only ${mainBranch} and ${fixBranches}* are checked here."
          echo "nixlab: what follows from $branch's pins (nix run .#fix)..."
          timeout --kill-after=60 ${toString timeoutMinutes}m ${nixFlakes} run "path:$PWD#fix" \
            || fail "nix run .#fix failed on $branch (above)."
          git add -A
          if ! git diff --cached --quiet; then
            git commit -qm "chore: nix run .#fix"
            git push -q origin "HEAD:refs/heads/$branch" || { echo "nixlab: $branch moved on meanwhile."; exit 0; }
            echo "nixlab: pushed what follows from its pins: that push's own run checks it."
            exit 0
          fi
          echo "nixlab: checking $branch@''${sha:0:7} (at most ${toString timeoutMinutes} minutes; nothing is published)..."
          timeout --kill-after=60 ${toString timeoutMinutes}m ${checkBin} "$work" \
            || fail "the check failed on $branch (above): it isn't merged by itself."
          echo "nixlab: the check passed."
          exit 0
        fi
      ''}

      echo "nixlab: checking ${mainBranch}@''${sha:0:7} (at most ${toString timeoutMinutes} minutes)..."
      status=0
      timeout --kill-after=60 ${toString timeoutMinutes}m ${checkBin} "$work" || status=$?
      if [[ $status != 0 ]]; then
        [[ $status != 124 && $status != 137 ]] || fail "the check took longer than gitServer.check.timeoutMinutes (${toString timeoutMinutes}): the nodes stay on the last good commit."
        fail "the check failed (above): the nodes stay on the last good commit. Fix it, commit and push again."
      fi
      echo "nixlab: the check passed."

      # Turning gitServer off: only once gitRepository has it.
      if [[ -f ${varsFile} ]] && turned=$(nix-instantiate --eval --strict --json --expr \
        "let v = import $PWD/${varsFile}; in if (v.gitServer or { }).enable or false then \"\" else v.gitRepository or \"-\"" 2>/dev/null) \
        && turned=''${turned//\"/} && [[ -n $turned ]]; then
        [[ $turned != - ]] || fail "this commit turns gitServer off without a gitRepository to go back to: set it."
        have=$(timeout 60 git ls-remote "$turned" refs/heads/${mainBranch} 2>/dev/null | cut -f1) || have=""
        [[ $have == "$sha" ]] \
          || fail "this commit turns gitServer off: the nodes then read $turned, which doesn't have it yet. Push it there first, then here (any nixlab command offers to do both)."
      fi

      head=$sha
      # The Secrets the check generated, committed on top of it.
      if [[ -s $work/generated ]]; then
        xargs -a "$work/generated" git add --
        names=$(sed 's|^secrets/k8s/||; s|\.yaml$||' "$work/generated" | paste -sd ' ' -)
        git commit -qm "chore(secrets): generate $names [skip ci]"
        if ! git push -q origin HEAD:${mainBranch}; then
          echo "nixlab: ${mainBranch} moved on meanwhile: its own run generates them and renders."
          exit 0
        fi
        head=$(git rev-parse HEAD)
        echo "nixlab: generated Secrets committed (''${head:0:7}): git pull to get them."
      fi

      # The render, committed to renderedBranch (its own history).
      mkdir "$work/publish"
      cp -rL --no-preserve=mode "$work/render/." "$work/publish/"
      printf '# %s\n\nGenerated Kubernetes manifests. Do not edit by hand: the lab-hosted\nrepository renders them from ${mainBranch} on every push. Argo CD or Flux syncs from here.\n' ${renderedBranch} >"$work/publish/README.md"
      export GIT_INDEX_FILE=$work/render-index
      git --work-tree="$work/publish" add -A
      tree=$(git write-tree)
      unset GIT_INDEX_FILE
      parents=()
      if git fetch -q origin ${renderedBranch} 2>/dev/null; then
        parent=$(git rev-parse FETCH_HEAD)
        parents=(-p "$parent")
        if [[ $(git rev-parse "$parent^{tree}") == "$tree" ]]; then
          echo "nixlab: rendered manifests unchanged."
          parents=()
        fi
      fi
      if [[ ''${#parents[@]} -gt 0 ]] || ! git ls-remote --exit-code origin refs/heads/${renderedBranch} >/dev/null; then
        commit=$(git commit-tree "$tree" "''${parents[@]}" -m "render: ${mainBranch}@''${head:0:7}")
        git push -q origin "$commit:refs/heads/${renderedBranch}"
        echo "nixlab: rendered into ${renderedBranch} (''${commit:0:7}): the cluster syncs it."
      fi

      # What the nodes upgrade from.
      git push -q -f origin "$head:refs/heads/${candidateBranch}"
      echo "nixlab: ''${head:0:7} passed: signed onto the checked branch within a minute (nixlab-git-sign), the nodes upgrade to it."
    '';
  };
}
