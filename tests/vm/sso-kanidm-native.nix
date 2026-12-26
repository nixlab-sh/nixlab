# NixOS VM test of Kanidm as the SSO provider, without Kubernetes
# (sso.provider = "kanidm", capabilities.native: nixpkgs' services.kanidm,
# unlike Dex). One machine: Kanidm's own HTTPS behind Caddy (it refuses
# plain HTTP, unlike Authelia's backend), the generic oauth2-proxy in
# front of an app (apps.<name>.auth: Kanidm's forwardAuth is null, like
# Dex's).
{
  pkgs,
  images,
  mkVmLab,
  mkVmTest,
  vmNode,
  nativeSingle,
  soloMaster,
  whoamiNative,
}:

let
  domain = "yourdomain.example.com";
  authHost = "auth.${domain}";
  app = "whoami.${domain}";
  login = "login.${domain}";
  rootCa = "/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt";
  curl =
    extra:
    "curl -sS --max-time 10 --cacert ${rootCa} --resolve ${authHost}:443:127.0.0.1 --resolve ${app}:443:127.0.0.1 --resolve ${login}:443:127.0.0.1 ${extra}";

  # vm-test is a public client: Kanidm requires PKCE for every one.
  # $verifier: a random code_verifier (RFC 7636); $challenge: its S256
  # code_challenge, in pure coreutils (no openssl in this image).
  pkce = ''
    verifier=$(head -c 32 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=\n')
    hex=$(printf '%s' "$verifier" | sha256sum | cut -d' ' -f1)
    esc=$(printf '%s' "$hex" | sed 's/\(..\)/\\x\1/g')
    challenge=$(printf "$esc" | base64 | tr '+/' '-_' | tr -d '=\n')
  '';
  authJar = "/tmp/jar";
  # alice's own raw token (login' writes it below): server/core/src/
  # https/oauth2.rs's own routes (authorise, its permit, /oauth2/token)
  # extract identity through AuthorisationHeaders, never
  # VerifiedClientInformation - the Authorization header only, no cookie
  # fallback (unlike /v1/person/*/_credential/_update, the last subtest
  # below) - so the OIDC subtest sends this as one instead of the cookie
  # jar it can't use there.
  authToken = "/tmp/alice-token";
  # /v1/auth's stepped login (Init2/Begin/Cred) is browser-internal and
  # unsupported for a direct client (kanidm/kanidm#3672, #4195 - its
  # maintainers point at the CLI or OAuth2 instead): alice's own login
  # below drives `kanidm login` instead, the same package (pkgs.kanidm_1_12)
  # and route (through Caddy, its real certificate) as everything else
  # here.
  kanidmCli = "kanidm --url https://${authHost} --ca ${rootCa}";
  tokenCache = "$HOME/.cache/kanidm_tokens";
  # `kanidm login` never touches ${authJar} (its own session is a bearer
  # token, cached at ${tokenCache} - tools/cli/src/cli/session.rs, keyed
  # by alice's spn): the second-factor subtest below still wants her
  # session in that cookie jar, unchanged, so this bridges the one token
  # `login` just cached into it as Kanidm's own "bearer" cookie (proto/
  # src/internal/mod.rs' COOKIE_BEARER_TOKEN - the same cookie /v1/auth's
  # own "issue":"cookie" would have set on success; server/core/src/
  # https/extractors/mod.rs's ClientAuthInfo accepts either it or an
  # Authorization header there), and separately into ${authToken} (the
  # raw value, for the OIDC subtest's own header, above).
  login' = ''
    set -e
    pass=$(cat /run/secrets/nixlab-kanidm-password-alice)
    rm -f ${authJar}
    KANIDM_PASSWORD="$pass" ${kanidmCli} login -D alice
    ${kanidmCli} self whoami -D alice --output json | grep -q '"alice'
    token=$(jq -r '.instances[""].tokens | to_entries[0].value' ${tokenCache})
    [ -n "$token" ] && [ "$token" != null ]
    printf '%s\tFALSE\t/\tTRUE\t4102444800\tbearer\t%s\n' "${authHost}" "$token" > "${authJar}"
    printf '%s' "$token" > ${authToken}
  '';

  # Reauthenticating and registering a TOTP, raw (verified against kanidm/
  # server's own proto/src/internal/credupdate.rs and v1.rs; never the
  # CLI, which prompts interactively - no way to script that here):
  # - POST /v1/reauth, body "token" (AuthIssueSession::Token - its own
  #   serde rename_all = "lowercase" on a unit variant is the bare
  #   string), with the existing (read-only) token's own Authorization
  #   header: grants a fresh password step on the SAME identity, tracked
  #   by the auth-session-id cookie its response sets (curl's own cookie
  #   jar carries it into the next call, the same as a browser would).
  # - POST /v1/auth, body {"step":{"cred":{"password":...}}} (the same
  #   stepped protocol login's own CLI drives - the comment on login',
  #   above, still holds: not done through the CLI for THIS call either,
  #   but these two POSTs alone, with no QR code or consent step, are
  #   simple enough to script directly): on success, a NEW token -
  #   privileged (ReadWrite) for a short window, unlike the old one.
  # - GET /v1/person/alice/_credential/_update with it: 200 now (the
  #   subtest's own first check already proved the OLD token gets 403
  #   here) - a [CUSessionToken, CUStatus] tuple.
  # - POST /v1/credential/_update, body ["totpgenerate", CUSessionToken]
  #   (CURequest's own tags ARE lowercase; CURegState's own aren't - no
  #   rename_all on that enum, so its "TotpCheck" stays PascalCase):
  #   Kanidm hands back a TotpSecret - raw bytes, hex-encoded here for
  #   oathtool's own default input (its algo field is already "SHA1"/
  #   "SHA256"/"SHA512", TotpAlgo's own Display, matching oathtool's
  #   --totp=ALGORITHM exactly).
  # - A code computed from that secret, POSTed back as
  #   ["totpverify", [code, label]] - the actual proof a second factor
  #   can really be registered (not only that the write boundary exists).
  # - POST /v1/credential/_commit to make it her account's real credential.
  reauthAndRegisterTotp = ''
    set -e
    pass=$(cat /run/secrets/nixlab-kanidm-password-alice)
    oldtoken=$(cat ${authToken})
    cont=$(${curl "-b ${authJar} -c ${authJar} -H \"Authorization: Bearer $oldtoken\" -H 'Content-Type: application/json' -d '\"token\"'"} https://${authHost}/v1/reauth)
    echo "$cont" | grep -q '"password"' || { echo "reauth didn't offer a password step: $cont" >&2; exit 1; }
    pwbody=$(jq -n --arg pw "$pass" '{"step":{"cred":{"password":$pw}}}')
    succ=$(${curl "-b ${authJar} -c ${authJar} -H \"Authorization: Bearer $oldtoken\" -H 'Content-Type: application/json' -d \"$pwbody\""} https://${authHost}/v1/auth)
    newtoken=$(echo "$succ" | jq -r '.state.success')
    [ -n "$newtoken" ] && [ "$newtoken" != null ] || { echo "reauth's password step didn't succeed: $succ" >&2; exit 1; }
    cu=$(${curl "-H \"Authorization: Bearer $newtoken\""} https://${authHost}/v1/person/alice/_credential/_update)
    cutoken=$(echo "$cu" | jq -r '.[0].token')
    [ -n "$cutoken" ] && [ "$cutoken" != null ] || { echo "no credential-update session: $cu" >&2; exit 1; }
    genbody=$(jq -n --arg t "$cutoken" '["totpgenerate", {"token": $t}]')
    gen=$(${curl "-X POST -H \"Authorization: Bearer $newtoken\" -H 'Content-Type: application/json' -d \"$genbody\""} https://${authHost}/v1/credential/_update)
    algo=$(echo "$gen" | jq -r '.mfaregstate.TotpCheck.algo' | tr '[:lower:]' '[:upper:]')
    digits=$(echo "$gen" | jq -r '.mfaregstate.TotpCheck.digits')
    step=$(echo "$gen" | jq -r '.mfaregstate.TotpCheck.step')
    secrethex=""
    for b in $(echo "$gen" | jq -r '.mfaregstate.TotpCheck.secret | join(" ")'); do
      secrethex="$secrethex$(printf '%02x' "$b")"
    done
    [ -n "$secrethex" ] || { echo "no TOTP secret in: $gen" >&2; exit 1; }
    code=$(oathtool --totp="$algo" --digits="$digits" --time-step-size="''${step}s" "$secrethex")
    # oathtool may print a leading zero (e.g. "012345"): the wire format
    # is a plain u32, not a zero-padded string - $((10#$code)) forces
    # base 10 (bash would otherwise read a leading zero as octal) and
    # drops it, the same integer Kanidm's own verification compares.
    codeNum=$((10#$code))
    verbody=$(jq -n --argjson code "$codeNum" --arg t "$cutoken" '[{"totpverify": [$code, "nixlab-test"]}, {"token": $t}]')
    ver=$(${curl "-X POST -H \"Authorization: Bearer $newtoken\" -H 'Content-Type: application/json' -d \"$verbody\""} https://${authHost}/v1/credential/_update)
    echo "$ver" | jq -e '.can_commit == true' >/dev/null || { echo "TOTP verify didn't make the session committable: $ver" >&2; exit 1; }
    commitbody=$(jq -n --arg t "$cutoken" '{"token": $t}')
    commitCode=$(${curl "-X POST -H \"Authorization: Bearer $newtoken\" -H 'Content-Type: application/json' -o /dev/null -w '%{http_code}' -d \"$commitbody\""} https://${authHost}/v1/credential/_commit)
    [ "$commitCode" = 200 ] || { echo "commit failed, HTTP $commitCode" >&2; exit 1; }
  '';

  lab = mkVmLab {
    overrides = nativeSingle // {
      sso = {
        enable = true;
        provider = "kanidm";
        # The same relaxation as the Kubernetes lab's (tests/labs/
        # network.nix): this lab's identities only ever get a generated
        # password, never a passkey/TOTP, so Kanidm's default (MFA
        # required) would reject committing it.
        requireMfa = false;
        clients = [
          {
            id = "vm-test";
            public = true;
            redirectURIs = [ "http://localhost/callback" ];
          }
          # The generic oauth2-proxy (apps/auth.nix, the login below) is
          # its own client too: the oauth2-proxy Secret's existing
          # client-id (tests/vm/secrets/k8s/auth/oauth2-proxy.yaml,
          # "test-client-id") and auth.oidcIssuer's path, below.
          {
            id = "test-client-id";
            public = true;
            redirectURIs = [ "https://${login}/oauth2/callback" ];
          }
        ];
      };
      auth = {
        provider = "oidc";
        oidcIssuer = "https://${authHost}/oauth2/openid/test-client-id";
        allowedEmails = [ "alice@example.com" ];
      };
    };
    replace.nodes.tmaster = soloMaster "192.168.1.1";
    extraAppModules = [ (whoamiNative { auth = true; }) ];
  };
in
mkVmTest {
  name = "nixlab-sso-kanidm-native";
  inherit lab;
  node = {
    imports = [ (vmNode lab "tmaster" { cores = 2; }) ];
    virtualisation.oci-containers.containers.whoami.imageFile = images.vm-native-app.whoami;
    # oauth2-proxy itself (not this test's own curl calls, which --resolve
    # instead) needs to resolve authHost to reach Kanidm's own OIDC
    # discovery (auth.oidcIssuer, above): a real lab's own DNS server
    # (Pi-hole/AdGuard/...) does this for every app; this VM runs none.
    networking.hosts."127.0.0.1" = [ authHost ];
    environment.systemPackages = [
      pkgs.curl
      pkgs.jq
      pkgs.kanidm_1_12
      # oathtool: computes the TOTP code the registering-a-second-factor
      # subtest needs, from the raw secret Kanidm hands back.
      pkgs.oath-toolkit
    ];
  };

  subtests = [
    {
      name = "Caddy and Kanidm come up";
      steps = [
        {
          waitForUnit = "multi-user.target";
          timeout = 600;
        }
        { waitForUnit = "podman-whoami.service"; }
        {
          waitForUnit = "kanidm.service";
          timeout = 300;
        }
        {
          desc = "Caddy made its internal CA";
          waitUntil = "test -s ${rootCa}";
          timeout = 120;
        }
        {
          desc = "Kanidm answers at auth.<domain> (through Caddy, to its own HTTPS)";
          waitUntil = "[ \"$(${curl "-o /dev/null -w '%{http_code}'"} https://${authHost}/status)\" = 200 ]";
          timeout = 300;
        }
      ];
    }
    {
      name = "alice signs in with her own password";
      steps = [
        {
          desc = "kanidm-provision (persons, their passwords, OAuth2 clients) has finished successfully, before anyone logs in - its own readiness signal, not alice's login retrying until it happens to be done";
          waitForUnit = "kanidm-provision.service";
          timeout = 120;
        }
        {
          desc = "`kanidm login`, her generated password (never a fixture: fetched from where it's decrypted); her account already given it (kanidm-provision, above)";
          waitUntil = login';
          timeout = 300;
        }
      ];
    }
    {
      name = "an OIDC client gets a token, with PKCE";
      steps = [
        {
          desc = "the public client (vm-test) gets an authorization code, with alice's session - permitting the one-time consent prompt first";
          succeed = ''
            ${pkce}
            bearer="Authorization: Bearer $(cat ${authToken})"
            url="https://${authHost}/oauth2/authorise?client_id=vm-test&redirect_uri=http%3A%2F%2Flocalhost%2Fcallback&response_type=code&scope=openid+profile+email&state=vmteststate&code_challenge=$challenge&code_challenge_method=S256"
            resp=$(${curl "-H \"$bearer\" -o /tmp/authresp.json -w '%{redirect_url}'"} "$url")
            if [ -z "$resp" ]; then
              token=$(jq -r '.ConsentRequested.consent_token // empty' /tmp/authresp.json)
              [ -n "$token" ] || { echo "no redirect and no consent token" >&2; cat /tmp/authresp.json >&2; exit 1; }
              resp=$(${curl "-H \"$bearer\" -o /dev/null -w '%{redirect_url}'"} "https://${authHost}/oauth2/authorise/permit?token=$token")
            fi
            code=$(echo "$resp" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p')
            [ -n "$code" ] || { echo "no authorization code (redirect: $resp)" >&2; exit 1; }
            token=$(${curl "-X POST -d client_id=vm-test -d grant_type=authorization_code -d code=$code -d code_verifier=$verifier -d redirect_uri=http://localhost/callback"} https://${authHost}/oauth2/token | jq -r .id_token)
            [ -n "$token" ] && [ "$token" != null ]
          '';
          timeout = 120;
        }
      ];
    }
    {
      name = "the generic oauth2-proxy protects the app, instead of a forward-auth endpoint of Kanidm's own";
      steps = [
        {
          # Kanidm's own OIDC discovery document gives its
          # authorization_endpoint as /ui/oauth2 (its browser-facing login
          # page, which itself drives /oauth2/authorise once signed in) -
          # oauth2-proxy reads that generically and redirects here, never
          # straight to /oauth2/authorise (what a direct, already-
          # authenticated client like the OIDC subtest above uses).
          desc = "without a session, the app sends you to Kanidm's own login page, back to login.<domain>";
          succeed = "r=$(${curl "-o /dev/null -w '%{http_code} %{redirect_url}'"} https://${app}/); echo \"$r\" >&2; case \"$r\" in 302\\ https://${authHost}/ui/oauth2*redirect_uri=https%3A%2F%2F${login}%2Foauth2%2Fcallback*) ;; *) exit 1 ;; esac";
        }
      ];
    }
    {
      name = "registering a second factor (a real one, end to end)";
      steps = [
        {
          # Not 404 (no such route): the endpoint exists. Not 200 either -
          # verified against kanidmd's own proto/src/internal/token.rs: a
          # token `kanidm login` issues is UatPurpose::ReadOnly from the
          # start (purpose_privilege_state -> PrivilegesActive::False, no
          # expiry to wait out), and every write - including her own
          # self-service credential update - needs ReadWrite, which only
          # a fresh reauth grants (the next step).
          desc = "with alice's own read-only session, Kanidm refuses to start it (403, not 404)";
          succeed = "r=$(${curl "-b ${authJar} -o /dev/null -w '%{http_code}'"} https://${authHost}/v1/person/alice/_credential/_update); [ \"$r\" = 403 ]";
        }
        {
          desc = "reauthenticating, she gets a real TOTP from Kanidm, computes the code it asks for, and registers it as her own second factor";
          succeed = reauthAndRegisterTotp;
          timeout = 60;
        }
      ];
    }
  ];

  onFailure = [
    "journalctl -u kanidm -u kanidm-tls-cert -u kanidm-domain-rename -u kanidm-recover -u kanidm-provision -u oauth2-proxy -u caddy --no-pager | tail -120"
  ];
}
