# The lab-hosted repository's workflow (.forgejo/workflows/<file>): every
# push to main runs ./check.nix's nixlab-lab-check on the node's runner
# (runs-on its label: host mode, the node's own Nix). Forgejo reads
# .forgejo/workflows/ instead of .github/workflows/ when it's there, so
# GitHub's own workflows in the repository don't run on it. ./native.nix
# writes it into the repository (and back, when it differs): nixlab's, not
# yours to edit. Its secrets: NIXLAB_REPOSITORY, the repository's URL with
# a token that may push to it (the check commits the render), set by
# ./native.nix too. With fixBranches (Renovate's branch prefix, or null),
# a push to one of those branches runs it too: what follows from its pins
# first, then the check, nothing published (./check.nix).
{
  runnerLabel,
  mainBranch,
  fixBranches ? null,
}:

{
  file = ".forgejo/workflows/nixlab.yml";
  text = ''
    # nixlab's check of every push to ${mainBranch} (docs: Without GitHub): the
    # same steps as CI on GitHub, on your node; on success the render and
    # the branch the nodes upgrade from move to it. Written by nixlab: your
    # edits are put back.
    name: nixlab
    on:
      push:
        branches: [${mainBranch}${if fixBranches == null then "" else '', "${fixBranches}**"''}]
    jobs:
      check:
        runs-on: ${runnerLabel}
        steps:
          - name: Check, render, publish
            env:
              NIXLAB_REPOSITORY: ''${{ secrets.NIXLAB_REPOSITORY }}
              NIXLAB_COMMIT: ''${{ github.sha }}
              NIXLAB_BRANCH: ''${{ github.ref_name }}
            run: nixlab-lab-check "$NIXLAB_REPOSITORY" "$NIXLAB_COMMIT" "$NIXLAB_BRANCH"
  '';
}
