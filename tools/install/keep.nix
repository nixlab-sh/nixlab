# nixlab keep <new folder>: the demo lab (sh nixlab.sh try) made your own,
# real lab, in a new folder: `sh nixlab.sh try --keep <folder>`, the tour's
# last step, or `nixlab keep <folder>` in the demo lab itself (docs: Try
# it, "Keeping it"). It:
# - starts from nixlab's template, as `nixlab.sh new` does (none of the
#   demo's files: its published age key, its secrets, its VM's hardware
#   config, its local git server and S3, its history);
# - carries over the apps you left enabled in the demo's vars.nix, as you
#   left them (runtimes too);
# - asks the rest the way nixlab start does (tools/install/questions.nix):
#   you, the lab's shape, your network, your domain, where its repo lives;
# - runs init: your age key (an existing one of yours, or a new one; never
#   the demo's), secrets.yaml and secrets/k8s/ generated afresh and
#   encrypted for it, a paper backup offered (nixlab secrets backup-key);
# - commits, and pushes (GitHub, or any git URL) only once you say so;
# - says how to install your machine when it's ready. The demo lab and its
#   VM are left as they are.
# --dry-run: every step, without doing any of them. Refuses outside a demo
# lab, and a folder that already holds a lab (or anything else).
{
  pkgs,
  mkTool,
  varsPath,
  tools,
  # What the new lab starts from (tests: the same, runnable in the sandbox).
  template ? ../../template,
  ...
}:

let
  questions = import ./questions.nix;
  # The demo's published, throwaway key (demo/README.md): what marks a demo
  # lab, and what your lab must never be encrypted for.
  demoKey = ../../demo/age-key.txt;
in
mkTool {
  name = "keep";
  runtimeInputs = with pkgs; [
    age
    coreutils
    curl
    diffutils
    findutils
    gawk
    git
    gnugrep
    gnused
    iproute2
    jq
    nix
    nixfmt
    openssh
  ];
  text = ''
    usage() { echo "usage: nixlab keep <new folder> [--dry-run]" >&2; exit 2; }
    refuse() { echo "nixlab keep: $*" >&2; exit 1; }
    dir="" dry=0
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --dry-run) dry=1 ;;
        -*) usage ;;
        *) [[ -z $dir ]] || usage; dir=$1 ;;
      esac
      shift
    done

    demo=$PWD
    demo_pub=$(age-keygen -y ${demoKey})
    if [[ ! -f age-key.txt ]] || ! cmp -s age-key.txt ${demoKey}; then
      refuse "$demo isn't nixlab's demo lab (sh nixlab.sh try makes one): there's nothing here to keep. A lab of your own from scratch: nixlab start."
    fi
    if [[ -z $dir && $dry == 0 && -t 0 ]]; then
      read -r -p "   Where to put your lab (a new folder): " dir </dev/tty
    fi
    [[ -n $dir ]] || usage
    [[ $dir == /* ]] || dir=''${NIXLAB_CALLER_DIR:-$PWD}/$dir
    if [[ -e $dir/${varsPath} || -e $dir/flake.nix ]]; then
      refuse "$dir already holds a lab: keep makes a new one and never overwrites one. Pick a new folder."
    fi
    if [[ -e $dir && ( ! -d $dir || -n $(ls -A "$dir") ) ]]; then
      refuse "$dir isn't an empty folder: pick a new one."
    fi
    age_key=''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}
    if [[ -f $age_key ]] && age-keygen -y "$age_key" 2>/dev/null | grep -qxF "$demo_pub"; then
      refuse "$age_key (SOPS_AGE_KEY_FILE) is the demo's published key, never for a real lab: unset SOPS_AGE_KEY_FILE, or point it at your own key."
    fi

    # The demo's apps as you left them, and its shape (with Kubernetes or
    # not), from its vars.nix as Nix reads it: an edit anywhere in it counts.
    demo_eval() { nix-instantiate --eval --strict --argstr vars "$demo/${varsPath}" -E "{ vars }: $1"; }
    apps=$(demo_eval '(import vars).apps or { }')
    demo_shape=$(demo_eval 'if (import vars).kubernetes.enable or true then "single" else "simple"' | tr -d '"')

    if [[ $dry == 1 ]]; then
      if [[ -f $age_key ]]; then key="your age key, $age_key (already there)"; else key="a new age key, $age_key"; fi
      echo "nixlab keep --dry-run: what it would do (nothing is changed, nothing pushed)"
      echo "  1. $dir: nixlab's template, a new git repository (none of the demo's files, keys, secrets or history)"
      echo "  2. vars.nix: the demo's apps, as you left them: $apps"
      echo "     (its demo-only settings -- domain, local git server and S3, the VM's machine -- stay behind)"
      echo "  3. ask, as nixlab start does: you, your lab's shape (the demo's: $demo_shape), your network, your domain, where its repo lives (GitHub, or any git URL)"
      echo "  4. keys and secrets (nixlab init): $key, never the demo's; the cluster SSH key; secrets.yaml and secrets/k8s/ generated afresh, encrypted for it; a paper backup of the key offered (nixlab secrets backup-key)"
      echo "  5. commit it; push it only once you say so"
      echo "  6. say how to install your machine; the demo lab ($demo) and its VM are left as they are"
      exit 0
    fi

    ${questions}
    printf '%snixlab keep%s: the demo lab, made your own.\n' "$bold" "$off"
    hint "Enter accepts the answer in [brackets]."

    step "A new lab, from nixlab's template"
    mkdir -p "$dir"
    cp -R ${template}/. "$dir/"
    chmod -R u+w "$dir"
    cd "$dir"
    git init -q
    vars=${varsPath}
    say "OK: $dir (none of the demo's keys, secrets or history)"

    step "Your apps, from the demo"
    last=$(grep -n '^}' "$vars" | tail -n 1 | cut -d: -f1)
    {
      head -n "$((last - 1))" "$vars"
      printf '\n  # Your apps, kept from the demo (nixlab keep): docs/catalog.md.\n  apps = %s;\n' "$apps"
      tail -n "+$last" "$vars"
    } >"$vars.new"
    mv "$vars.new" "$vars"
    nixfmt "$vars"
    say "OK: $apps"

    ask_you
    ask_shape "$demo_shape"
    ask_network
    ask_domain
    ask_repo

    step "Keys and secrets"
    had_key=0
    [[ ! -f $age_key ]] || had_key=1
    # (Nix only sees the files git knows about: init reads the new settings.)
    git add -A
    NIXLAB_SETTINGS_CHANGED=1 NIXLAB_SHAPE=$shape ${tools.init}/bin/nixlab-init
    if [[ -n $token ]]; then printf '%s' "$token" | ${tools.secrets}/bin/nixlab-secrets set cloudflare_token >/dev/null; say "OK: Cloudflare token stored, encrypted."; fi
    if grep -rlF --exclude-dir=.git "$demo_pub" . >&2; then
      refuse "the files above are encrypted for the demo's published key: not committed. Check SOPS_AGE_KEY_FILE and .sops.yaml, then run nixlab rekey."
    fi
    if [[ $had_key == 1 ]]; then
      hint "Your age key was already there: a paper backup of it, if you haven't made one: nixlab secrets backup-key"
    fi

    step "Saving your lab"
    git add -A
    git diff --cached --quiet || commit "nixlab keep: my lab, from nixlab's demo"
    push_repo

    step "Next: your machine"
    say "Your lab is $dir. The demo lab ($demo) and its VM are left as they are."
    say "When your machine is ready (booted from nixlab's installer, or any Linux with SSH), in $dir:"
    say "  nixlab add-node <name> root@<its address> --master"
    hint "(its entry in vars.nix, then nixlab install: reads its hardware, erases its disk, installs nixlab)"
    hint "Not sure of its address? Boot it from the installer, then: nixlab discover"
  '';
}
