# NixOS VM test of the lab's people (users.<name>, docs/people.md), on one
# machine without Kubernetes: declared once, they get an account from
# single sign-on's provider (Authelia, the core one: its users file) and
# from an app without single sign-on (Jellyfin: its own accounts, made
# through its API by the entry's labSettings.users mapping), each with a
# password generated into the secrets (never in Nix). Then bob is removed
# from vars.nix (the machine switches to that system, as a deploy does):
# his logins are refused on both, and his Jellyfin account is still there,
# disabled, never deleted.
{
  pkgs,
  baseVars,
  alsoSystem,
  mkVmLab,
  mkVmTest,
  vmNode,
  nativeSingle,
  soloMaster,
}:

let
  inherit (pkgs) lib;
  domain = "yourdomain.example.com";
  authHost = "auth.${domain}";
  rootCa = "/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt";
  curl = "curl -sS --max-time 10 --cacert ${rootCa} --resolve ${authHost}:443:127.0.0.1";
  labWith =
    users:
    mkVmLab {
      overrides = nativeSingle // {
        sso = {
          enable = true;
          provider = "authelia";
        };
        apps.jellyfin.enable = true;
      };
      replace = {
        nodes.tmaster = soloMaster "192.168.1.1";
        inherit users;
      };
    };
  labs = {
    # alice and bob (tests/labs/base.nix).
    both = labWith baseVars.users;
    # bob removed.
    alice = labWith { inherit (baseVars.users) alice; };
  };

  # Authelia's first factor for a user, with the password in a file: its
  # answer's status ("OK", or "KO" when refused).
  autheliaLogin = user: file: ''
    ${curl} -H 'Content-Type: application/json' \
      -d "$(jq -n --arg u ${user} --arg p "$(cat ${file})" '{username: $u, password: $p}')" \
      -X POST https://${authHost}/api/firstfactor | jq -r .status
  '';
  # Jellyfin's own login, straight to it (no single sign-on): its HTTP
  # status.
  jellyfin = "http://127.0.0.1:8096";
  client = ''MediaBrowser Client="nixlab-test", Device="vm", DeviceId="nixlab-test", Version="1"'';
  jellyfinLogin = user: file: ''
    curl -s -o /dev/null -w '%{http_code}' -X POST ${jellyfin}/Users/AuthenticateByName \
      -H 'Authorization: ${client}' -H 'Content-Type: application/json' \
      -d "$(jq -n --arg u ${user} --arg p "$(cat ${file})" '{Username: $u, Pw: $p}')"
  '';
  # Jellyfin's accounts, as its first admin sees them.
  jellyfinUsers = ''
    token=$(curl -sf -X POST ${jellyfin}/Users/AuthenticateByName \
      -H 'Authorization: ${client}' -H 'Content-Type: application/json' \
      -d "$(jq -n --arg p "$(cat /run/secrets/nixlab-jellyfin-admin-account-password)" '{Username: "admin", Pw: $p}')" \
      | jq -r .AccessToken)
    curl -sf ${jellyfin}/Users -H 'Authorization: ${client}, Token="'"$token"'"'
  '';
  # Where the test keeps bob's passwords: his secrets go with him.
  kept = "/tmp/bob";
in
mkVmTest {
  name = "nixlab-users";
  node = {
    imports = [
      (vmNode labs.both "tmaster" {
        cores = 2;
        memory = 4096;
        diskSize = 8192;
        persist = 4096;
      })
      # The same machine with bob removed from users.
      (alsoSystem {
        option = "users";
        value = "both";
        lab = labs.both;
        to = {
          value = "alice";
          lab = labs.alice;
        };
        etc = "alice";
        # A native app's NixOS module is imported from the lab's render
        # when the machine is built (lib/build/mk-nixlab.nix), not through
        # the module arguments alsoSystem swaps: the system without bob
        # takes his lab's own Jellyfin accounts step, as a deploy of that
        # lab would build it.
        extraModules = [
          {
            systemd.services.jellyfin-users.script = lib.mkForce labs.alice.nixosConfigurations.tmaster.config.systemd.services.jellyfin-users.script;
          }
        ];
      })
    ];
    system.switch.enable = true;
    environment.systemPackages = [
      pkgs.curl
      pkgs.jq
    ];
  };

  subtests = [
    {
      name = "Authelia and Jellyfin come up, Jellyfin making the users' accounts";
      steps = [
        {
          waitForUnit = "multi-user.target";
          timeout = 600;
        }
        {
          waitForUnit = "authelia-main.service";
          timeout = 300;
        }
        {
          desc = "Caddy made its internal CA";
          waitUntil = "test -s ${rootCa}";
          timeout = 120;
        }
        {
          desc = "Authelia answers at auth.<domain>";
          waitUntil = "${curl} https://${authHost}/api/health | grep -ic OK >/dev/null";
          timeout = 300;
        }
        {
          desc = "jellyfin-users made alice's and bob's accounts (after its first start's admin)";
          waitForUnit = "jellyfin-users.service";
          timeout = 1200;
        }
        {
          desc = "both accounts are there, on";
          succeed = ''
            u=$(${jellyfinUsers})
            for n in alice bob; do
              [ "$(printf '%s' "$u" | jq -r --arg n "$n" '.[] | select(.Name == $n) | .Policy.IsDisabled')" = false ]
            done
          '';
        }
        {
          desc = "bob's passwords, kept (his secrets go with him)";
          succeed = "mkdir -p ${kept} && cp /run/secrets/nixlab-authelia-password-bob ${kept}/authelia && cp /run/secrets/nixlab-jellyfin-user-bob-password ${kept}/jellyfin";
        }
      ];
    }
    {
      name = "a declared user signs in: single sign-on (Authelia) and an app without it (Jellyfin)";
      steps = [
        {
          desc = "bob signs in to Authelia, his generated password";
          waitUntil = "[ \"$(${autheliaLogin "bob" "${kept}/authelia"})\" = OK ]";
          timeout = 120;
        }
        {
          desc = "bob signs in to Jellyfin, his own account's generated password";
          succeed = "[ \"$(${jellyfinLogin "bob" "${kept}/jellyfin"})\" = 200 ]";
        }
        {
          desc = "so does alice";
          succeed = ''
            [ "$(${autheliaLogin "alice" "/run/secrets/nixlab-authelia-password-alice"})" = OK ]
            [ "$(${jellyfinLogin "alice" "/run/secrets/nixlab-jellyfin-user-alice-password"})" = 200 ]
          '';
        }
      ];
    }
    {
      name = "bob removed from users: his accounts disabled, never deleted";
      steps = [
        {
          desc = "the machine switches to its system without bob (a deploy)";
          succeed = "/etc/nixlab-test-alice/bin/switch-to-configuration test";
        }
        {
          desc = "jellyfin-users ran again, disabling bob's account";
          waitUntil = "journalctl -u jellyfin-users --no-pager | grep -q \"bob isn't a user any more\"";
          timeout = 600;
        }
        {
          desc = "Authelia refuses bob's login (he's out of its users file): its own refusal, KO, not a connection error";
          waitUntil = "[ \"$(${autheliaLogin "bob" "${kept}/authelia"})\" = KO ]";
          timeout = 300;
        }
        {
          desc = "Jellyfin refuses bob's login: its own refusal (401 or 403), not a connection error";
          succeed = "case \"$(${jellyfinLogin "bob" "${kept}/jellyfin"})\" in 401|403) ;; *) exit 1 ;; esac";
        }
        {
          desc = "bob's Jellyfin account is still there (his data with it), disabled";
          succeed = ''
            u=$(${jellyfinUsers})
            [ "$(printf '%s' "$u" | jq -r '.[] | select(.Name == "bob") | .Policy.IsDisabled')" = true ]
          '';
        }
        {
          desc = "alice still signs in to both";
          waitUntil = ''
            [ "$(${autheliaLogin "alice" "/run/secrets/nixlab-authelia-password-alice"})" = OK ] \
              && [ "$(${jellyfinLogin "alice" "/run/secrets/nixlab-jellyfin-user-alice-password"})" = 200 ]
          '';
          timeout = 300;
        }
      ];
    }
  ];

  onFailure = [
    "journalctl -u authelia-main -u authelia-config -u caddy --no-pager | tail -60"
    "journalctl -u jellyfin -u jellyfin-users --no-pager | tail -80"
  ];
}
