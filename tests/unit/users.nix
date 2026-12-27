# The lab's people (users.<name>: the contract lib/catalog/users.nix,
# docs/people.md), declared once and read by every feature that has users:
# - each single sign-on provider maps them as its contract's data says
#   (Authelia: its users file; Kanidm: a person each, through its API;
#   Dex: no accounts, a warning for a user it can't sign in)
# - the old separate lists folded in: the VPN's devices are theirs
#   (users.<name>.vpn), the NAS's accounts the users its shares name
# - an app without single sign-on makes an account for each where its
#   entry maps it (Jellyfin's labSettings.users), its password generated
# - removing a user disables their accounts, never deletes them: the
#   shared sync runs the entry's disable step for an account it made
#   before (checked by running it), Kanidm expires a person, Authelia
#   leaves them out of its file
{
  lib,
  pkgs,
  baseVars,
  expect,
  is,
  labs,
  master,
  mkTestLab,
  object,
  typedVars,
  typeVars,
  k8sVars,
  variants,
}:

let
  nixlabDeps = import ../nixlab-deps.nix { inherit lib; };
  contract = nixlabDeps.nixlab.catalog.users;
  providers = nixlabDeps.nixlab.core.sso.providers;
  has = s: lib.any (lib.hasInfix s);

  # The users as single sign-on gives them to apps, with groups.
  withGroups = lib.recursiveUpdate baseVars { users.bob.groups = [ "family" ]; };
  ssoUsers = (typedVars withGroups)._nixlab.derived.sso.users;

  # Authelia's users file, in its Kubernetes render (its init container's
  # script writes it).
  autheliaScripts =
    lib.concatMapStrings (c: lib.concatStringsSep " " (c.command or [ ]))
      (object labs.sso-authelia-vm "authelia" "Deployment" "authelia").spec.template.spec.initContainers;
  # Kanidm's provisioning for two users, one in a group.
  kanidmStep = providers.kanidm.usersStep {
    cli = "kanidm";
    users = ssoUsers;
  };

  warningsWith =
    vars:
    (typeVars {
      vars = lib.recursiveUpdate baseVars vars;
    }).warnings;
  carol = {
    email = "carol@example.org";
    displayName = "Carol";
    groups = [ "friends" ];
  };

  # Jellyfin natively (the catalog's pilot lab): its accounts' unit.
  nativeWith =
    apps:
    master (
      mkTestLab (
        lib.recursiveUpdate variants.catalog {
          overrides.apps.jellyfin = apps;
        }
      )
    );
  jellyfinUnit = (nativeWith { }).systemd.services.jellyfin-users;
  onlyAlice = nativeWith { users = [ "alice" ]; };

  # ...and on Kubernetes (the base lab runs k3s): its sidecar.
  catalogWith =
    vars:
    import ../../modules/apps/catalog.nix {
      inherit lib;
      userVars = typedVars (lib.recursiveUpdate baseVars vars);
    };
  kubeJellyfin =
    own:
    let
      c = catalogWith {
        apps.jellyfin = {
          enable = true;
        }
        // own;
      };
      v = typedVars (
        lib.recursiveUpdate baseVars {
          apps.jellyfin = {
            enable = true;
          }
          // own;
        }
      );
      settings = c.settingsOf "jellyfin" v.apps.jellyfin;
    in
    {
      inherit settings;
      inherit (c.kubernetesArgs "jellyfin" settings) args;
      errors = c.formErrors;
    };
  kube = kubeJellyfin { };
  sidecar = lib.findFirst (s: s.name == "users") null kube.args.sidecars;
  mounts = map (m: m.mountPath) sidecar.volumeMounts;

  # The shared sync, run for real: a fake app whose steps only log, its
  # state in a file, three deploys (alice and bob; bob removed; bob back).
  person = n: {
    email = "${n}@example.org";
    displayName = n;
    admin = false;
    passwordFile = "/dev/null";
  };
  syncFor =
    names:
    "nixlab_users_state=$PWD/state/.nixlab-users\n"
    + contract.sync (lib.genAttrs names person) {
      create = ''echo "create $name" >> log'';
      enable = ''echo "enable $name" >> log'';
      disable = ''echo "disable $name" >> log'';
    };
  syncRun = pkgs.runCommand "test-users-sync" { } ''
    set -eu
    cd "$(mktemp -d)"
    none() {
      if grep -q "$1" log; then
        echo "unexpected: $1" >&2
        exit 1
      fi
    }
    ${syncFor [
      "alice"
      "bob"
    ]}
    grep -qx 'create alice' log && grep -qx 'create bob' log
    none disable
    : > log
    ${syncFor [ "alice" ]}
    grep -qx 'disable bob' log
    none 'disable alice'
    none 'create bob'
    grep -qx bob state/.nixlab-users
    : > log
    ${syncFor [ "alice" ]}
    grep -qx 'disable bob' log
    : > log
    ${syncFor [
      "alice"
      "bob"
    ]}
    grep -qx 'enable bob' log
    none disable
    touch $out
  '';
in
{
  # Removing a user disables, never deletes: the sync, run for real.
  users-sync-disables = syncRun;

  users = expect "users" [
    # The contract and the providers' data.
    (is (lib.all
      (
        p:
        lib.all (k: providers.${p}.users ? ${k}) [
          "provisions"
          "how"
          "carries"
          "removed"
        ]
        && providers.${p}.users.removed != ""
      )
      (lib.attrNames providers)
    ) "every SSO provider says, as data, how it takes the lab's users and what removing one does")
    (is (
      ssoUsers.alice == {
        email = "alice@example.org";
        displayName = "Alice";
        admin = true;
        groups = [ contract.adminGroup ];
      }
      && ssoUsers.bob.groups == [ "family" ]
    ) "single sign-on's users: their email, name and groups, an admin's with the admins group")

    # Each provider's mapping.
    (is (
      lib.hasInfix ''"alice":{"displayname":"Alice","email":"alice@example.org","groups":["admins"],'' autheliaScripts
      && lib.hasInfix ''"bob":{"displayname":"Bob","email":"bob@example.org","password":'' autheliaScripts
    ) "Authelia: an account each in its users file, their name, email and groups (alice an admin)")
    (is
      (
        lib.hasInfix "kanidm person update alice --displayname Alice --mail alice@example.org" kanidmStep
        && lib.hasInfix "kanidm person create bob Bob" kanidmStep
        && lib.hasInfix "kanidm group set-members family bob" kanidmStep
        && lib.hasInfix "kanidm group set-members admins alice" kanidmStep
        && lib.hasInfix "kanidm person validity expire-at alice never" kanidmStep
        && lib.hasInfix ''kanidm person validity expire-at "$id" now'' kanidmStep
        && !(lib.hasInfix "person delete" kanidmStep)
        && !(lib.hasInfix "group delete" kanidmStep)
      )
      "Kanidm: a person each (name, email, groups), on; a person made before for a user no longer declared expires, never deleted"
    )
    (is
      (
        has "users.carol: Dex (sso.provider) doesn't provision users" (warningsWith {
          sso = {
            enable = true;
            provider = "dex";
          };
          users.carol = carol;
        })
        && has "(Authelia, Kanidm)" (warningsWith {
          sso = {
            enable = true;
            provider = "dex";
          };
          users.carol = carol;
        })
        && has "users.carol.groups: Dex (sso.provider) doesn't pass groups on" (warningsWith {
          sso = {
            enable = true;
            provider = "dex";
          };
          users.carol = carol;
        })
        && !(has "users.alice: Dex" (warningsWith {
          sso = {
            enable = true;
            provider = "dex";
          };
        }))
        && !(has "doesn't provision users" (warningsWith {
          sso.enable = true;
          users.carol = carol;
        }))
      )
      "Dex can't provision a user without a VPN device, nor pass groups on: a warning names each (and the providers that can); Authelia warns of neither"
    )

    # The old lists, folded in.
    (is (
      (k8sVars { }).wireguardUsers.alice == baseVars.users.alice.vpn.alice
      // {
        user = "alice";
        ssoUser = "alice";
      }
      &&
        (k8sVars {
          users.alice.vpn.alice-phone = baseVars.users.alice.vpn.alice // {
            ip = "10.0.100.9";
          };
        }).wireguardUsers.alice-phone.ssoUser == "alice"
    ) "the VPN's devices are their users' (users.<name>.vpn): each signs in as its user")
    (is (
      let
        m = master labs.nas;
      in
      m.users.users ? alice && m.users.users ? bob && m.sops.secrets ? nas_password_bob
    ) "the NAS's accounts are the users its shares name")

    # An app without single sign-on.
    (is
      (
        lib.hasInfix "name=alice\n" jellyfinUnit.script
        && lib.hasInfix "name=bob\n" jellyfinUnit.script
        && lib.hasInfix "/run/secrets/nixlab-jellyfin-user-bob-password" jellyfinUnit.script
        && lib.hasInfix ".IsDisabled = true" jellyfinUnit.script
        && !(lib.hasInfix "-X DELETE" jellyfinUnit.script)
        && lib.elem "jellyfin.service" jellyfinUnit.after
      )
      "natively, Jellyfin makes an account for each user (their generated password), and disables, never deletes, one no longer declared"
    )
    (is (
      !(lib.hasInfix "name=bob\n" onlyAlice.systemd.services.jellyfin-users.script)
      && onlyAlice.sops.secrets ? nixlab-jellyfin-user-alice-password
      && !(onlyAlice.sops.secrets ? nixlab-jellyfin-user-bob-password)
    ) "apps.<name>.users picks who gets one (bob's, made before, disabled)")
    (is (
      lib.hasInfix "curl-jq" sidecar.image
      && lib.elem "/nixlab/secrets/user-alice" mounts
      && lib.elem "/nixlab/secrets/user-bob" mounts
      && lib.hasInfix ".IsDisabled = true" (lib.concatStringsSep " " sidecar.command)
      && kube.settings.users.people.bob.passwordFile == "/nixlab/secrets/user-bob/password"
    ) "on Kubernetes, the same steps in a sidecar, each user's Secret mounted")
    (is
      (
        (kubeJellyfin { users = [ "carol" ]; }).errors != [ ]
        &&
          has "apps.jellyfin.users: \"carol\" isn't one of the lab's users"
            (kubeJellyfin {
              users = [ "carol" ];
            }).errors
        &&
          has "doesn't take users"
            (catalogWith {
              apps.vaultwarden = {
                enable = true;
                users = [ "alice" ];
              };
            }).formErrors
      )
      "apps.<name>.users: a user who isn't one is refused, and so is the setting for an app that makes no accounts"
    )
    (is (
      !((kubeJellyfin { }).settings.users.people ? admin)
      && !(
        (catalogWith {
          firstAdmin.name = "alice";
          apps.jellyfin.enable = true;
        }).settingsOf
          "jellyfin"
          (typedVars (
            lib.recursiveUpdate baseVars {
              firstAdmin.name = "alice";
              apps.jellyfin.enable = true;
            }
          )).apps.jellyfin
      ).users.people
        ? alice
    ) "a user named like an app's first admin isn't made twice (that account is the first admin's)")
  ];
}
