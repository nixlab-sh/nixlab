# nixlab remote [--yes]: where your lab's repository lives (docs: Without
# GitHub), and your clone's origin following it. Turning gitServer.enable on
# or off is a deploy like any other (modules/core/git-server: the node
# copies the repository from gitRepository into Forgejo by itself); the one thing a
# deploy can't change is your own clone's origin. So every `nixlab`
# command first runs this with --pre-step (tools/cli.nix): quiet while
# origin matches, else it offers to repoint it (on a terminal; elsewhere
# it says so in one line, and --yes does it):
# - gitServer on, origin elsewhere (GitHub, or none yet), the lab-hosted
#   repository up: origin points at it (the old one stays as `previous`),
#   and what your branch has that it doesn't is pushed there (checked);
# - gitServer off, origin still the lab-hosted repository: your branch is
#   pushed to the old remote (`previous`, else gitRepository) and then to
#   the lab-hosted one (whose check won't let the nodes follow turning it off before the old
#   remote has the commit: the nodes read the old remote once they deploy
#   it), and origin points back there (the lab-hosted one stays as `lab`).
# Pushing there asks for a login of its Forgejo (the lab's own, not
# apps.forgejo): its admin, "nixlab", whose password is on the node (the
# message below says where), or an account it made for you.
{
  pkgs,
  lib,
  nixlab,
  vars,
  varsPath,
  ...
}:

let
  gs = import ../../modules/core/git-server { inherit lib; };
  server = gs.settingsOf nixlab vars;
  arg = lib.escapeShellArg;
in
# Not mkTool: outside a lab (where every command's pre-step runs too) it
# says nothing at all.
pkgs.writeShellApplication {
  name = "nixlab-remote";
  runtimeInputs = [
    pkgs.git
    pkgs.openssh
    pkgs.coreutils
  ];
  text = ''
    # (As the settings this tool was built with say: your vars.nix.)
    hosted=${if server.enable then "1" else "0"}
    lab=${arg server.pushUrl}
    lab_read=${arg server.readUrl}
    upstream=${arg (toString server.upstream)}
    pre=0
    yes=0
    for a in "$@"; do
      case $a in
        --pre-step) pre=1 ;;
        --yes) yes=1 ;;
        *)
          echo "usage: nixlab remote [--yes]" >&2
          exit 2
          ;;
      esac
    done
    top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
    cd "$top"
    [[ -f ${varsPath} ]] || exit 0
    # As configured (not get-url: that applies url.<base>.insteadOf).
    url_of() { git config --get "remote.$1.url" || true; }
    origin=$(url_of origin)
    say() { [[ $pre == 1 ]] || echo "$*"; }
    # offer "<question>": yes with --yes, asked on a terminal, else a
    # one-line notice (and no).
    offer() {
      [[ $yes == 1 ]] && return 0
      if [[ -t 0 && -t 1 ]]; then
        read -r -p "nixlab: $1 [Y/n] " reply </dev/tty
        [[ -z $reply || $reply == [yY]* ]]
      else
        echo "nixlab: $1 (nixlab remote --yes does it)" >&2
        return 1
      fi
    }
    # (Never in the way of the command it runs before.)
    keep() { git remote add "$1" "$2" 2>/dev/null || git remote set-url "$1" "$2"; }
    track() {
      git fetch -q origin || return 0
      git branch -q -u origin/main 2>/dev/null || true
    }

    if [[ $hosted == 1 ]]; then
      if [[ $origin == "$lab" ]]; then
        say "origin: the lab-hosted repository ($lab)."
        exit 0
      fi
      if ! timeout 10 git ls-remote --exit-code "$lab_read" refs/heads/main >/dev/null 2>&1; then
        say "gitServer is on; once ${toString server.host} has deployed it, origin can point at $lab."
        exit 0
      fi
      offer "your lab hosts its repository now ($lab); origin is ''${origin:-not set}. Point origin there?" || exit 0
      [[ -z $origin ]] || keep previous "$origin"
      keep origin "$lab"
      track
      if ! git merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
        echo "nixlab: pushing what it doesn't have yet (Forgejo checks it after)…"
        git push origin HEAD:main || echo "nixlab: refused (above): fix it, commit, push again." >&2
      fi
      echo "nixlab: origin is $lab now''${origin:+ (the one before: git remote get-url previous)}."
      echo "nixlab: its login: nixlab, password: ssh ${toString server.address} sudo cat ${gs.dir}/admin-password (git remembers it with a credential helper)."
    else
      if [[ $origin != "$lab" ]]; then
        say "origin: $origin (gitRepository: $upstream)."
        exit 0
      fi
      target=$(url_of previous)
      target=''${target:-$upstream}
      if [[ -z $target ]]; then
        echo "nixlab: gitServer is off, but there's no gitRepository to go back to: set it in ${varsPath}." >&2
        exit 0
      fi
      if ! git diff --quiet HEAD -- ${varsPath}; then
        echo "nixlab: gitServer is off in ${varsPath}: commit that, then the next nixlab command moves origin back to $target." >&2
        exit 0
      fi
      offer "gitServer is off: push this branch to $target, then to the lab-hosted repository, and point origin back at $target?" || exit 0
      # Already there before (pushed straight, its check then refused it):
      # a new commit, so the check runs again now that $target has it.
      if [[ "$(git rev-parse HEAD)" == "$(timeout 10 git ls-remote origin refs/heads/main 2>/dev/null | cut -f1)" ]]; then
        git commit -q --allow-empty -m "lab: gitServer off, back to $target"
      fi
      git push "$target" HEAD:main || {
        echo "nixlab: couldn't push to $target (above): nothing moved." >&2
        exit 0
      }
      git push origin HEAD:main || {
        echo "nixlab: the lab-hosted repository refused it (above): nothing moved." >&2
        exit 0
      }
      keep lab "$lab"
      keep origin "$target"
      track
      echo "nixlab: origin is $target again (the lab-hosted one: git remote get-url lab). The nodes follow at their next upgrade."
    fi
  '';
}
