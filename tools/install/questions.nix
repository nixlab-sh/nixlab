# The questions about a new lab, as bash functions: nixlab start asks them
# for your first lab, nixlab keep for the demo lab you keep
# (tools/install/keep.nix), so both ask the same way. Each answer can be
# given ahead (tests, scripts): NIXLAB_USERNAME, NIXLAB_TIMEZONE,
# NIXLAB_SHAPE (simple|single), NIXLAB_LAN_OK, NIXLAB_CLOUDFLARE (yes|no),
# NIXLAB_DOMAIN, NIXLAB_CLOUDFLARE_TOKEN, NIXLAB_REPO (owner/name on
# GitHub, or any git URL), NIXLAB_CREATE_REPO (y|n), NIXLAB_PUSH (y|n),
# NIXLAB_GITHUB=no (don't touch GitHub at all). On macOS, nixlab.sh passes
# what only the Mac can see: NIXLAB_LAN_SUBNET, NIXLAB_LAN_GATEWAY.
#
# They write $vars (vars.nix) and set, for what comes after them: user,
# shape, subnet, gateway, domain, cloudflare, token, repo (owner/name, or
# empty for a git URL) and repo_url.
''
  bold=$'\e[1m' dim=$'\e[2m' off=$'\e[0m'
  [[ -t 1 ]] || { bold="" dim="" off=""; }
  n=0
  step() { n=$((n + 1)); printf '\n%s%d. %s%s\n' "$bold" "$n" "$1" "$off"; }
  say() { printf '   %s\n' "$*"; }
  hint() { printf '   %s%s%s\n' "$dim" "$*" "$off"; }
  # ask VAR "question" default: the answer from $VAR, the terminal, or the default.
  ask() {
    local var=$1 question=$2 default=$3
    if [[ -n ''${!var:-} ]]; then reply=''${!var}
    elif [[ -t 0 ]]; then read -r -p "   $question [$default] " reply </dev/tty; reply=''${reply:-$default}
    else reply=$default; fi
  }
  # commit "message": as you (your git identity), or as nixlab if git has none yet.
  commit() {
    if git config user.email >/dev/null; then git commit -qm "$1"
    else git -c user.name=nixlab -c user.email=nixlab@localhost commit -qm "$1"; fi
  }
  set_var() { # set_var key value: in vars.nix, on its `  key = ...;` line
    sed -i -E "s|^(  $1 *= *).*;(.*)$|\1$2;\2|" "$vars"
  }

  # (Not every caller reads every answer.)
  # shellcheck disable=SC2034
  ask_you() {
    step "You"
    if grep -q '^  username = "youruser";' "$vars"; then
      ask NIXLAB_USERNAME "Your user name on the machines:" "''${USER:-admin}"; set_var username "\"$reply\""
      local tz
      tz=$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo UTC)
      ask NIXLAB_TIMEZONE "Time zone:" "$tz"; set_var timeZone "\"$reply\""
    fi
    user=$(grep -oP '^  username = "\K[^"]+' "$vars")
    say "OK: $user, $(grep -oP '^  timeZone = "\K[^"]+' "$vars")"
  }

  # ask_shape [default]: simple (no Kubernetes) or single (with it), for
  # init (NIXLAB_SHAPE).
  # shellcheck disable=SC2034
  ask_shape() {
    step "Your lab"
    say "This sets up one machine. Grow it into a cluster later with: nixlab grow"
    hint "Simple: lighter, apps run directly on the machine. Kubernetes: failover, single sign-on, more to run."
    ask NIXLAB_SHAPE "Simple (simple) or Kubernetes (single)?" "''${1:-simple}"
    case "$reply" in k*|single) shape=single ;; *) shape=simple ;; esac
  }

  # shellcheck disable=SC2034
  ask_network() {
    step "Your network"
    local dev
    gateway=''${NIXLAB_LAN_GATEWAY:-$(ip -4 route show default | awk '{print $3; exit}')}
    if [[ -n ''${NIXLAB_LAN_SUBNET:-} ]]; then subnet=$NIXLAB_LAN_SUBNET
    else
      dev=$(ip -4 route show default | awk '{print $5; exit}')
      subnet=$(ip -4 route show dev "$dev" scope link | awk '/\// {print $1; exit}')
    fi
    say "Found: network $subnet, router $gateway."
    ask NIXLAB_LAN_OK "Right? (y/n)" y
    if [[ $reply == n* ]]; then
      read -r -p "   Your network (e.g. 192.168.1.0/24): " subnet </dev/tty
      read -r -p "   Your router's address: " gateway </dev/tty
    fi
    sed -i -E "s|^(  lan\.subnet *= *).*;|\1\"$subnet\";|; s|^(  upstreamDns *= *).*;(.*)$|\1\"$gateway\";\2|" "$vars"
  }

  # shellcheck disable=SC2034
  ask_domain() {
    step "Your domain"
    hint "With a domain on Cloudflare, every app gets a real certificate. Without, nixlab runs its own: trust it once on each device."
    ask NIXLAB_CLOUDFLARE "Do you have a domain on Cloudflare? (y/n)" n
    if [[ $reply == y* ]]; then
      ask NIXLAB_DOMAIN "Your domain (apps will be <app>.<domain>):" "home.example.com"; domain=$reply
      while :; do
        token=''${NIXLAB_CLOUDFLARE_TOKEN:-}
        if [[ -z $token ]]; then
          hint "A token with Zone:DNS:Edit for that domain: https://dash.cloudflare.com/profile/api-tokens"
          read -r -s -p "   Cloudflare API token: " token </dev/tty; echo
        fi
        if curl -fsS -H "Authorization: Bearer $token" https://api.cloudflare.com/client/v4/user/tokens/verify | jq -e '.success' >/dev/null 2>&1; then
          say "OK: the token works."; break
        fi
        say "Cloudflare doesn't accept that token. Try again."; NIXLAB_CLOUDFLARE_TOKEN=""
        [[ -t 0 ]] || exit 1
      done
      set_var domain "\"$domain\""
      sed -i -E 's|^(  cloudflare\.enable *= *).*;|\1true;|' "$vars"
      cloudflare=true
    else
      ask NIXLAB_DOMAIN "A name for your lab's addresses:" "home.arpa"; domain=$reply
      set_var domain "\"$domain\""
      sed -i -E 's|^(  cloudflare\.enable *= *).*;|\1false;|' "$vars"
      cloudflare=false
      token=""
    fi
  }

  # ask_repo: where the lab's repo lives, GitHub (owner/name), any git
  # URL (Forgejo, Gitea, your own server): its gitRepository; or "lab", on
  # the lab itself (gitServer.enable, docs: Without GitHub). Nothing is
  # pushed here (push_repo, after asking).
  # shellcheck disable=SC2034
  ask_repo() {
    step "Where your lab's repo lives"
    hint "Your machine upgrades itself from it. Secrets in it are encrypted, so it can be public."
    local owner
    owner=$(command -v gh >/dev/null && gh api user -q .login 2>/dev/null || echo "you")
    hint "Or \"lab\": on the lab itself, no GitHub, no account (docs: Without GitHub)."
    ask NIXLAB_REPO "GitHub repo (owner/name), any git URL, or lab:" "$owner/$(basename "$PWD")"
    lab_repo=0
    if [[ $reply == lab ]]; then
      repo="" repo_url="" lab_repo=1
      # gitRepository left out: it becomes the lab-hosted repository's
      # address (modules/core/git-server).
      sed -i -E 's|^  gitRepository = .*$|  gitServer.enable = true; # the lab-hosted repository (nixlab remote show): gitRepository is its address|' "$vars"
      return 0
    fi
    if [[ $reply == *://* || $reply == *@*:* ]]; then repo="" repo_url=$reply
    else repo=$reply repo_url="https://github.com/$repo.git"; fi
    set_var gitRepository "\"$repo_url\""
  }

  # push_repo: the lab's commits to where ask_repo said, only once you say
  # so (NIXLAB_PUSH, NIXLAB_CREATE_REPO; without a terminal: not unless
  # asked to): any git URL as origin, or GitHub, creating the repo with gh.
  push_repo() {
    local d err
    if [[ -t 0 ]]; then d=y; else d=n; fi
    if [[ ''${lab_repo:-0} == 1 ]]; then
      say "Your repo will live on the lab's first master (gitServer.enable), checked and rendered there on every push."
      hint "Once that machine is installed: nixlab remote show says where to push, then git remote add origin <it> && git push -u origin main"
    elif [[ -z $repo ]]; then
      ask NIXLAB_PUSH "Push it to $repo_url? (y/n)" "$d"
      if [[ $reply == y* ]]; then
        git remote add origin "$repo_url" 2>/dev/null || git remote set-url origin "$repo_url"
        if err=$(git push -q -u origin HEAD 2>&1); then say "OK: pushed to $repo_url"
        else say "Couldn't push: $err"; hint "Fix that, then: git push -u origin HEAD"; fi
      else
        hint "Later: git remote add origin $repo_url && git push -u origin HEAD"
      fi
    elif [[ ''${NIXLAB_GITHUB:-yes} == no ]]; then
      hint "Not putting it on GitHub (NIXLAB_GITHUB=no)."
    elif command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
      if gh repo view "$repo" >/dev/null 2>&1; then
        ask NIXLAB_PUSH "Push it to github.com/$repo? (y/n)" "$d"
        if [[ $reply == y* ]]; then
          git remote add origin "$repo_url" 2>/dev/null || git remote set-url origin "$repo_url"
          git push -q -u origin HEAD || say "Couldn't push: push it yourself later (git push -u origin HEAD)."
        else
          hint "Later: git remote add origin $repo_url && git push -u origin HEAD"
        fi
      else
        ask NIXLAB_CREATE_REPO "Create github.com/$repo (public) and push? (y/n)" "$d"
        if [[ $reply == y* ]]; then
          if err=$(gh repo create "$repo" --public --source . --push 2>&1); then say "OK: https://github.com/$repo"
          else say "Couldn't create it: $err"; hint "Fix that, then: gh repo create $repo --public --source . --push"; fi
        else
          hint "Later: gh repo create $repo --public --source . --push"
        fi
      fi
    else
      hint "To put it on GitHub: install gh (cli.github.com), then: gh auth login && gh repo create $repo --public --source . --push"
    fi
  }
''
