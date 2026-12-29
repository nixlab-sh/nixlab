# The lab-hosted repository's workflow (.forgejo/workflows/<file>): every
# push to main runs ./check.nix's nixlab-lab-check on the node's runner
# (runs-on its label: host mode, the node's own Nix). Forgejo reads
# .forgejo/workflows/ instead of .github/workflows/ when it's there, so
# GitHub's own workflows in the repository don't run on it. ./native.nix
# writes it into the repository (and back, when it differs): nixlab's, not
# yours to edit. Its secrets: NIXLAB_REPOSITORY, the repository's URL with
# a token that may push to it (the check commits the render), set by
# ./native.nix too.
{
  runnerLabel,
  mainBranch,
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
        branches: [${mainBranch}]
    jobs:
      check:
        runs-on: ${runnerLabel}
        steps:
          - name: Check, render, publish
            env:
              NIXLAB_REPOSITORY: ''${{ secrets.NIXLAB_REPOSITORY }}
              NIXLAB_COMMIT: ''${{ github.sha }}
            run: nixlab-lab-check "$NIXLAB_REPOSITORY" "$NIXLAB_COMMIT"
  '';
}
