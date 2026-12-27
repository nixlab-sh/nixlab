# nixlab remote [show] | move-to-lab | move-to-url <url> [--dry-run]
# [--yes] [--no-commit]: where your lab's repository lives (docs: Without
# GitHub), and moving it, with the nodes following:
# - show: the remote the nodes and the cluster read (gitRepository) and,
#   lab-hosted (gitServer.enable), where you push;
# - move-to-lab: onto a node of the lab (modules/core/git-server). vars.nix
#   gets gitServer.enable = true without gitRepository (it then defaults to
#   the lab-hosted address), committed and pushed to your current remote,
#   which the nodes still read; `nixlab upgrade` makes the node start hosting
#   it; then this repository is pushed there (its check runs on the node:
#   the render, every node's configuration) and origin points there (the old
#   remote stays as `previous`);
# - move-to-url: back to GitHub (owner/name) or any git URL: this
#   repository pushed there first, then vars.nix's gitRepository set to it
#   (gitServer off), committed and pushed to the lab-hosted repository, which
#   the nodes still read, and there again; origin points there (the
#   lab-hosted one stays as `lab`), and `nixlab upgrade` moves the nodes
#   over. The repository on the node stays, unused, until you delete it.
# --dry-run: the plan only.
{
  pkgs,
  lib,
  nixlab,
  vars,
  mkTool,
  saveHelpers,
  varsPath,
  upgradeTool,
  ...
}:

let
  server = (import ../../modules/core/git-server { inherit lib; }).settingsOf nixlab.nodes vars;
  hosted = vars.gitServer.enable;
  hasAddress = server.node != null && (server.node.address or null) != null;
  arg = lib.escapeShellArg;
in
mkTool {
  name = "remote";
  runtimeInputs = [
    pkgs.git
    pkgs.openssh
    pkgs.gnused
    pkgs.gnugrep
    pkgs.coreutils
    upgradeTool
  ];
  text = ''
    file=${varsPath}
    ${saveHelpers}
    die() {
      echo "nixlab remote: $*" >&2
      exit 1
    }
    usage() {
      echo "usage: nixlab remote [show] | move-to-lab | move-to-url <owner/name or git URL> [--dry-run] [--yes] [--no-commit]" >&2
      exit 2
    }
    cmd=''${1:-show}
    [[ $# == 0 ]] || shift
    dry=0
    yes=0
    url=""
    while [[ $# -gt 0 ]]; do
      case $1 in
        --dry-run) dry=1 ;;
        --yes) yes=1 ;;
        --no-commit) no_commit=1 ;;
        -*) usage ;;
        *) url=$1 ;;
      esac
      shift
    done
    confirm() {
      [[ $yes == 1 ]] && return 0
      [[ -t 0 ]] || die "not on a terminal: --yes to go ahead"
      read -r -p "Go ahead? [y/N] " reply </dev/tty
      [[ $reply == [yY]* ]] || die "nothing changed."
    }
    # Points origin at $1, keeping the remote it had as $2.
    repoint() {
      local old
      old=$(git remote get-url origin 2>/dev/null || true)
      if [[ -n $old && $old != "$1" ]]; then
        git remote add "$2" "$old" 2>/dev/null || git remote set-url "$2" "$old"
      fi
      git remote set-url origin "$1" 2>/dev/null || git remote add origin "$1"
      if git fetch -q origin; then git branch -q -u origin/main 2>/dev/null || true; fi
      echo "origin is $1 now''${old:+ (the one before: git remote get-url $2)}."
    }

    case $cmd in
      show)
        ${
          if hosted then
            ''
              echo "Lab-hosted (gitServer.enable), on ${server.host}:"
              echo "  push to:  ${server.pushUrl}   (your SSH key, clusterSshKey)"
              echo "  read at:  ${vars.gitRepository}   (the nodes, Argo CD or Flux; your LAN only)"
              echo "Back to GitHub or another server: nixlab remote move-to-url <owner/name or git URL>"
            ''
          else
            ''
              echo "gitRepository: ${vars.gitRepository}"
              echo "On the lab itself instead (no account, nothing leaves your network): nixlab remote move-to-lab"
            ''
        }
        ;;

      move-to-lab)
        ${lib.optionalString hosted ''die "it's lab-hosted already (nixlab remote show)."''}
        ${lib.optionalString (!hasAddress) ''
          die "gitServer's node (${
            if server.node == null then "the first master: none yet" else server.node.hostname
          }) needs its fixed address (nodes.<name>.address): set it first."
        ''}
        echo "The plan:"
        echo "  1. $file: gitServer.enable = true, gitRepository left out (it becomes ${server.readUrl});"
        echo "     committed and pushed to your current remote (${vars.gitRepository}), which the nodes still read"
        echo "  2. nixlab upgrade: the nodes build that; ${toString server.host} starts hosting the repository"
        echo "  3. this repository pushed to ${server.pushUrl} (its check runs on ${toString server.host}: the render,"
        echo "     every node's configuration), and origin pointed there"
        echo "Then GitHub's CI and Renovate no longer apply: updates come with nixlab update, by hand (docs: Without GitHub)."
        [[ $dry == 0 ]] || exit 0
        confirm
        grep -qE '^  gitRepository = ' "$file" \
          || die "no '  gitRepository = ...;' line in $file: set gitServer.enable = true and remove gitRepository by hand."
        save_check "$file"
        sed -i -E 's|^  gitRepository = .*$|  gitServer.enable = true; # the lab-hosted repository (nixlab remote show): gitRepository is its address|' "$file"
        save "lab: host the repository on the lab (gitServer.enable)" "$file"
        if [[ $no_commit == 1 ]]; then
          echo "Then: commit and push it, nixlab upgrade, git push ${server.pushUrl} HEAD:main, and point origin there."
          exit 0
        fi
        [[ "$(git ls-remote origin refs/heads/main 2>/dev/null | cut -f1)" == "$(git rev-parse HEAD)" ]] \
          || die "your current remote doesn't have the change: push it, nixlab upgrade, then git push ${server.pushUrl} HEAD:main."
        nixlab-upgrade
        echo "Pushing to ${server.pushUrl} (checked there first)..."
        git push ${arg server.pushUrl} HEAD:main \
          || die "refused (above): fix it, commit, then git push ${server.pushUrl} HEAD:main."
        repoint ${arg server.pushUrl} previous
        ;;

      move-to-url)
        ${lib.optionalString (
          !hosted
        ) ''die "it isn't lab-hosted (gitRepository: ${vars.gitRepository})."''}
        [[ -n $url ]] || usage
        [[ $url == *://* || $url == *@*:* ]] || url="https://github.com/$url.git"
        echo "The plan:"
        echo "  1. this repository pushed to $url (create it there first, empty)"
        echo "  2. $file: gitRepository = \"$url\", gitServer off; committed and pushed to the lab-hosted repository"
        echo "     (which the nodes still read), and to $url; origin pointed there"
        echo "  3. nixlab upgrade: the nodes read $url from then on"
        echo "The repository on ${toString server.host} (${server.repoDir}) stays, unused: delete it when you're sure."
        [[ $dry == 0 ]] || exit 0
        confirm
        grep -qE '^  gitServer.enable = true;' "$file" \
          || die "no '  gitServer.enable = true;' line in $file: set gitRepository = \"$url\" and turn gitServer off by hand."
        git push "$url" HEAD:main || die "couldn't push to $url (above): nothing changed."
        save_check "$file"
        sed -i -E "s|^  gitServer.enable = true;.*$|  gitRepository = \"$url\";|" "$file"
        save "lab: the repository moves to $url" "$file"
        if [[ $no_commit == 1 ]]; then
          echo "Then: commit, push it here and to $url, nixlab upgrade, and point origin at $url."
          exit 0
        fi
        git push "$url" HEAD:main || die "couldn't push to $url (above): push it, then nixlab upgrade."
        repoint "$url" lab
        nixlab-upgrade
        ;;

      *) usage ;;
    esac
  '';
}
