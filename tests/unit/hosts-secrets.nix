# A host's own key opens only its own apps' Secrets (modules/hosts,
# tools/secrets/secrets.nix: add-recipient --host, sync-hosts), for real
# (age, sops) in the build sandbox:
# - .sops.yaml gets a rule of the host's own, first, for its copies'
#   folder (secrets/hosts/<host>/): the lab's recipients and the host's
#   key; no other rule has the host's key;
# - the host's key opens its copy of its app's Secret, and neither the
#   Secret in secrets/k8s/ nor secrets.yaml;
# - an app moved off the host takes its copy, and with it the host's key,
#   along (sync-hosts with that lab's data).
# The host's key is the published test key (tests/vm/age-key.txt).
{
  pkgs,
  testLib,
  mkTools,
  templateVars,
  templateSecretsData,
}:

let
  HOST = ../vm/age-key.txt;
  alone = key: "HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent SOPS_AGE_KEY_FILE=${key} sops -d";
  file = "pihole-system/pihole-admin.yaml";
  toolsWith =
    files:
    mkTools {
      vars = templateVars // {
        hosts.ubox = {
          hostname = "ubox";
          address = "192.168.1.30";
        };
      };
      secretsData = templateSecretsData // {
        hosts.ubox = files;
      };
    };
  onHost = toolsWith [ file ];
  movedOff = toolsWith [ ];
  rules = "yq -o json 'explode(.) | .creation_rules' .sops.yaml";
in
{
  tool-hosts-secrets = testLib.mkSandboxTest {
    name = "hosts-secrets";
    runtimeInputs = [
      onHost.init
      onHost.secrets
    ]
    ++ (with pkgs; [
      age
      sops
      yq-go
      jq
    ]);
    setup = ''
      cp -r ${../../template} repo && chmod -R u+w repo
      cp ${HOST} host.key
      cd repo
      printf 'pw-test-1\npw-test-1\n' | nixlab-init >/dev/null
      host_pub=$(age-keygen -y ../host.key)
    '';
    steps = [
      {
        desc = "add-recipient --host: the host's key on a rule of its own, for its copies' folder";
        succeed = ''
          nixlab-secrets add-recipient "$host_pub" --host ubox --no-commit > out.txt 2>&1 || { cat out.txt >&2; false; }
          ${rules} | jq -e --arg p "$host_pub" '.[0].path_regex | startswith("secrets/hosts/ubox/")' >/dev/null
          ${rules} | jq -e --arg p "$host_pub" '.[0].key_groups[0].age | index($p) != null' >/dev/null
        '';
      }
      {
        desc = "no other rule has the host's key (not secrets/k8s/, not secrets.yaml)";
        succeed = ''${rules} | jq -e --arg p "$host_pub" '[.[1:][] | .. | strings | select(. == $p)] | length == 0' >/dev/null'';
      }
      {
        desc = "the host's key opens its copy of its app's Secret";
        succeed = "${alone "../host.key"} secrets/hosts/ubox/${file} | grep -c stringData >/dev/null";
      }
      {
        desc = "and neither the Secret in secrets/k8s/ nor secrets.yaml";
        succeed = "! ${alone "../host.key"} secrets/k8s/${file} >/dev/null 2>&1 && ! ${alone "../host.key"} secrets.yaml >/dev/null 2>&1";
      }
      {
        desc = "an app moved off the host: its copy goes, and the host's key with it";
        succeed = ''
          ${movedOff.secrets}/bin/nixlab-secrets sync-hosts --no-commit
          [ ! -e secrets/hosts/ubox/${file} ]
          ! grep -rqF "$host_pub" secrets/k8s secrets.yaml
        '';
      }
    ];
  };
}
