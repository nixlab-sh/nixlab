# NixOS VM test of the settings for every app (mail, signups, timeZone,
# firstAdmin: lib/catalog/app-settings.nix), set once for the lab and
# rendered by each entry's own mapping (its labSettings) on both runtimes,
# on a one-node lab with k3s:
# - natively, Forgejo (apps.forgejo.runtime = "native"): its mailer, open
#   sign-ups and time zone in its app.ini, and its first admin made under
#   the lab's name, signing in with the generated password
# - on Kubernetes, Vaultwarden (its image): the same mail, sign-ups and
#   time zone in its environment; Uptime Kuma (its image): its first admin
#   made under the lab's name by its init container, the time zone too
# - the node's own time zone is the lab's
# (No mail password: the VM tests' secrets are encrypted fixtures, and a
# mail user's is a value of yours. Its Secret and its use on both sides
# are tests/unit/app-settings.nix's.)
{
  pkgs,
  mkVmLab,
  mkVmTest,
  vmNode,
  allLayersOff,
}:

let
  inherit (pkgs) lib;
  lab = mkVmLab {
    overrides = allLayersOff // {
      nodes.tmaster.address = "192.168.1.1";
      # Once, for every app taking them.
      mail = {
        host = "smtp.example.org";
        from = "lab@example.org";
      };
      signups = "open";
      timeZone = "Europe/Berlin";
      firstAdmin.name = "egor";
      apps = {
        forgejo = {
          enable = true;
          runtime = "native";
        };
        vaultwarden = {
          enable = true;
          # (VPN-only by default: this lab has no VPN.)
          exposure = "lan";
        };
        uptime-kuma.enable = true;
      };
    };
  };
  # Vaultwarden's and Uptime Kuma's images (their own tests' groups).
  images = import ./images.nix { inherit pkgs; };
  preloaded =
    builtins.attrValues images.vm-catalog-vaultwarden
    ++ builtins.attrValues images.vm-catalog-uptime-kuma;
  k = "k3s kubectl";
  # A variable in an app's container.
  envIn = app: var: "${k} -n ${app} exec deploy/${app} -c ${app} -- printenv ${var}";
  ini = "/var/lib/forgejo/custom/conf/app.ini";
in
mkVmTest {
  name = "nixlab-app-settings";
  inherit lab;
  node = {
    imports = [
      (vmNode lab "tmaster" {
        memory = 6144;
        cores = 4;
        diskSize = 10240;
        persist = 8192;
        images = preloaded;
      })
    ];
    # Preloaded images keep only their tag (no internet to resolve digests).
    modules.k8s.stripImageDigests = true;
    environment.systemPackages = [ pkgs.curl ];
  };

  subtests = [
    {
      name = "natively: Forgejo";
      steps = [
        {
          waitForUnit = "multi-user.target";
          timeout = 900;
        }
        {
          desc = "the node's time zone is the lab's";
          succeed = "[ \"$(timedatectl show -p Timezone --value)\" = Europe/Berlin ]";
        }
        {
          waitForUnit = "forgejo.service";
          timeout = 600;
        }
        {
          waitUntil = "curl -fsS http://127.0.0.1:3000/api/healthz";
          timeout = 300;
        }
        {
          desc = "its mailer, sign-ups and time zone are the lab's";
          succeed = lib.concatStringsSep " && " [
            "grep -Eq '^SMTP_ADDR *= *smtp.example.org$' ${ini}"
            "grep -Eq '^FROM *= *lab@example.org$' ${ini}"
            "grep -Eq '^DISABLE_REGISTRATION *= *false$' ${ini}"
            "grep -Eq '^DEFAULT_UI_LOCATION *= *Europe/Berlin$' ${ini}"
          ];
        }
        {
          desc = "its first admin is the lab's, with the generated password";
          waitUntil = "curl -fsS -u \"egor:$(cat /run/secrets/nixlab-forgejo-admin-account-password)\" http://127.0.0.1:3000/api/v1/user | grep -q '\"is_admin\":true'";
          timeout = 300;
        }
      ];
    }
    {
      name = "on Kubernetes: Vaultwarden and Uptime Kuma";
      steps = [
        {
          waitUntil = "${k} -n vaultwarden rollout status deploy/vaultwarden --timeout=10s";
          timeout = 1200;
        }
        {
          desc = "Vaultwarden's mail, sign-ups and time zone are the lab's";
          succeed = lib.concatStringsSep " && " [
            "[ \"$(${envIn "vaultwarden" "SMTP_HOST"})\" = smtp.example.org ]"
            "[ \"$(${envIn "vaultwarden" "SMTP_FROM"})\" = lab@example.org ]"
            "[ \"$(${envIn "vaultwarden" "SIGNUPS_ALLOWED"})\" = true ]"
            "[ \"$(${envIn "vaultwarden" "TZ"})\" = Europe/Berlin ]"
          ];
        }
        {
          waitUntil = "${k} -n uptime-kuma rollout status deploy/uptime-kuma --timeout=10s";
          timeout = 1200;
        }
        {
          desc = "Uptime Kuma's first admin is the lab's, made by its init container; its time zone too";
          succeed = "${k} -n uptime-kuma logs deploy/uptime-kuma -c admin | grep -F 'uptime-kuma admin: made the account \"egor\"' && [ \"$(${envIn "uptime-kuma" "TZ"})\" = Europe/Berlin ]";
        }
      ];
    }
  ];

  onFailure = [
    "journalctl -u forgejo -u forgejo-admin --no-pager | tail -60"
    "${k} get pods -A -o wide 2>&1; ${k} -n vaultwarden describe pods | tail -40; ${k} -n uptime-kuma describe pods | tail -40"
    "${k} -n uptime-kuma logs deploy/uptime-kuma --all-containers --tail=60 2>&1"
  ];
}
