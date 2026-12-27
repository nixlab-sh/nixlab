# { lib, images, ... }: both the NixOS module (natively, or as a NixOS
# image on Kubernetes) and its official image (on Kubernetes), so it's
# chosen over the NixOS image by default (docs/catalog-entries.md).
{ lib, images, ... }:

let
  port = 8096;
  # Its release, as its image's tag says: native follows the image
  # (`version` below), so both sides run this one.
  version = lib.pipe images.jellyfin [
    (lib.splitString "@")
    lib.head
    (lib.splitString ":")
    lib.last
  ];
  # Its data: /var/lib/jellyfin natively is /config in its image (the
  # image's own default, kept: JELLYFIN_DATA_DIR). (Named as its volume was
  # before volumes had names: its claim and backups keep theirs.)
  data = {
    size = "10Gi";
    native = "/var/lib/jellyfin";
    kubernetes = "/config";
  };
  # Its transcoding cache: /var/cache/jellyfin natively (the NixOS module's
  # own default, separate from its data) is /cache in its image. Not kept
  # across a restart's worth keeping, so not backed up.
  cache = {
    size = "2Gi";
    native = "/var/cache/jellyfin";
    kubernetes = "/cache";
    backup = false;
  };
  # Its admin account (the lab's first admin, app.firstAdmin: "admin" by
  # default), with the generated password: Jellyfin's
  # setup wizard lets anyone who reaches it first make the admin and finish
  # it (there's no setting to close it ahead of time). So at its first
  # start it listens on localhost only (nobody else reaches it: its own
  # network.xml, the only way to change what it binds to), the wizard is
  # driven through its own REST API (the same calls its web client makes:
  # no login needed before the wizard completes), and it stops; then it
  # starts for real. Once: a mark in its data says it's done (also when an
  # admin was there already: that one stays). Natively before its unit's
  # start, on Kubernetes in an init container. The same steps on both
  # sides; where its files are differs.
  adminStep =
    {
      command, # argv to run the server itself
      dataDir, # its data (the mark goes next to it)
      configDir, # where its network.xml goes
      name, # the account's
      passwordFile,
    }:
    ''
      set -eu
      mark="${dataDir}/.nixlab-admin"
      if [ -e "$mark" ]; then exit 0; fi
      mkdir -p "${configDir}"
      # Bind to localhost only for this first start (its own setting: no
      # env var for it). An existing network.xml (an install from before
      # this entry, or settings changed after) is moved aside, not
      # overwritten, and always put back once the wizard is done or this
      # fails, so the real start binds where the gateway reaches it with
      # the user's own settings, not nixlab's default.
      netxml="${configDir}/network.xml"
      kept="$netxml.nixlab-keep"
      restore() {
        if [ -e "$kept" ]; then
          mv -f "$kept" "$netxml"
        else
          rm -f "$netxml"
        fi
      }
      trap restore EXIT
      if [ -e "$netxml" ]; then
        mv "$netxml" "$kept"
      fi
      cat > "$netxml" <<'EOF'
      <?xml version="1.0" encoding="utf-8"?>
      <NetworkConfiguration xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        <LocalNetworkAddresses>
          <string>127.0.0.1</string>
        </LocalNetworkAddresses>
      </NetworkConfiguration>
      EOF
      echo "jellyfin admin: its first start, on localhost only"
      ${lib.escapeShellArgs command} &
      pid=$!
      base=http://127.0.0.1:${toString port}
      up=0
      for _ in $(seq 1 270); do
        if curl -fsS "$base/health" >/dev/null 2>&1; then
          up=1
          break
        fi
        sleep 2
      done
      rc=1
      if [ "$up" = 1 ]; then
        password=$(cat ${passwordFile})
        name=${lib.escapeShellArg name}
        body=$(printf '{"Name":"%s","Password":"%s"}' "$name" "$password")
        # Its health path answers before its startup wizard's own
        # endpoints do (its user manager isn't initialized yet): a 503
        # here is retried, not given up on.
        ok=0
        code=""
        for _ in $(seq 1 30); do
          # Its first user exists once this is asked for one (it's made
          # with no name or password yet).
          curl -fsS "$base/Startup/User" >/dev/null 2>&1 || true
          # (Not reached at all is retried too: its health path first
          # answers from its startup server, which goes away before the
          # real one listens.)
          code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' \
            -d "$body" "$base/Startup/User") || code=000
          if [ "$code" = 204 ]; then
            echo "jellyfin admin: made the account \"$name\""
            ok=1
            break
          elif [ "$code" = 403 ]; then
            echo "jellyfin admin: an admin account is there already"
            ok=1
            break
          fi
          sleep 2
        done
        if [ "$ok" = 1 ]; then
          curl -fsS -X POST "$base/Startup/Complete" >/dev/null && rc=0
        else
          echo "jellyfin admin: its setup didn't take the account (HTTP $code)" >&2
        fi
      else
        echo "jellyfin admin: no answer from Jellyfin in 10 minutes" >&2
      fi
      kill "$pid" 2>/dev/null || true
      wait "$pid" || true
      if [ "$rc" = 0 ]; then
        : > "$mark"
      fi
      exit "$rc"
    '';
  # Its accounts for the lab's users (labSettings.users below:
  # lib/catalog/users.nix), through its own REST API (the calls its web
  # client makes), signed in as its first admin: each user's made if
  # missing (their first password generated: the Secret
  # jellyfin-user-<name>, the value jellyfin_user_<name>_password), then
  # on (its policy's IsDisabled) and an admin or not (IsAdministrator); a
  # user no longer declared has theirs disabled, never deleted (their
  # watch history, favourites and settings stay). Nothing else of an
  # account is touched (its password once made, its libraries, its
  # settings). The same steps natively (a oneshot, after Jellyfin) and on
  # Kubernetes (a sidecar, images.curl-jq: its own image has no jq); the
  # list of who it made accounts for is in its data (.nixlab-users), so
  # backups and runtime switches carry it.
  usersStep =
    {
      users,
      adminName,
      adminPasswordFile,
      state,
    }:
    ''
      base=http://127.0.0.1:${toString port}
      client='MediaBrowser Client="nixlab", Device="nixlab", DeviceId="nixlab-users", Version="1"'
      up=0
      for _ in $(seq 1 150); do
        if curl -fsS "$base/health" >/dev/null 2>&1; then
          up=1
          break
        fi
        sleep 2
      done
      # Its health path answers before its user manager does (503 until
      # then): signing in is retried, not given up on.
      token=""
      if [ "$up" = 1 ]; then
        for _ in $(seq 1 90); do
          token=$(curl -fsS -X POST "$base/Users/AuthenticateByName" -H "Authorization: $client" \
            -H 'Content-Type: application/json' \
            -d "$(jq -n --arg u ${lib.escapeShellArg adminName} --arg p "$(cat ${adminPasswordFile})" '{Username: $u, Pw: $p}')" \
            2>/dev/null | jq -r '.AccessToken') || token=""
          if [ -n "$token" ] && [ "$token" != null ]; then
            break
          fi
          sleep 2
        done
      fi
      if [ -z "$token" ] || [ "$token" = null ]; then
        echo "jellyfin users: couldn't sign in as its admin, nothing changed" >&2
        exit 1
      fi
      auth="$client, Token=\"$token\""
      accounts=$(curl -fsS "$base/Users" -H "Authorization: $auth")
      idOf() { printf '%s' "$accounts" | jq -r --arg n "$1" '.[] | select(.Name == $n) | .Id'; }
      # Its policy, changed by a jq filter ($2): it takes the whole of it
      # back, so it's read first.
      policy() {
        p=$(curl -fsS "$base/Users/$1" -H "Authorization: $auth" | jq -c ".Policy | $2")
        curl -fsS -X POST "$base/Users/$1/Policy" -H "Authorization: $auth" \
          -H 'Content-Type: application/json' -d "$p" >/dev/null
      }
      nixlab_users_state=${state}
      ${users.sync}
    '';
  # Its own steps for each user (labSettings.users.steps, run by the
  # contract's sync inside usersStep above, its shell functions there).
  userSteps = {
    create = ''
      id=$(idOf "$name")
      if [ -z "$id" ]; then
        id=$(curl -fsS -X POST "$base/Users/New" -H "Authorization: $auth" \
          -H 'Content-Type: application/json' \
          -d "$(jq -n --arg n "$name" --arg p "$(cat "$passwordFile")" '{Name: $n, Password: $p}')" \
          | jq -r '.Id')
        echo "jellyfin users: made $name's account"
      fi
    '';
    enable = ''
      policy "$id" ".IsDisabled = false | .IsAdministrator = $admin"
    '';
    disable = ''
      id=$(idOf "$name")
      if [ -n "$id" ]; then
        policy "$id" '.IsDisabled = true'
        echo "jellyfin users: $name isn't a user any more: their account is disabled (not deleted)"
      fi
    '';
  };
in
{
  # nixpkgs' own jellyfin is the source of truth now (fix moves the
  # image's tag to match; Renovate doesn't): overriding its build to an
  # arbitrary tag (what follows = "image" did before) meant carrying its
  # own .NET SDK and jellyfin-web/nodejs pairing by hand, which nixpkgs'
  # own jellyfin and jellyfin-web (built together, one asserting the
  # other's version) stopped tracking together once nixpkgs moved past
  # it - the same reasoning catalog/immich.nix gives for never overriding
  # Immich's own build at all.
  version = {
    follows = "nixpkgs";
  };
  meta = {
    category = "Media";
    title = "Jellyfin";
    icon = "jellyfin";
    description = "Stream your movies, shows and music to any device. Its account \"admin\" is made at its first start: its password is `nixlab secrets get jellyfin_admin_account_password` (change it in its settings after, if you like).";
    homepage = "https://jellyfin.org";
    health = "/health";
    exposure = "lan";
    # Full runtime switching: native + Kubernetes (its image), handover and
    # parity, both below (docs/catalog-entries.md, "Catalog tiers").
    tier = "popular";
  };
  # The lab-wide settings it takes (docs/configuration.md, "Settings for
  # every app"): sign-ups closed (it has none: an admin makes accounts),
  # its time zone (TZ, on both sides), its first admin (adminStep above),
  # whose password is generated (the Secret jellyfin-admin-account, the
  # value jellyfin_admin_account_password: the contract's,
  # lib/catalog/app-settings.nix), and an account for each of the lab's
  # users (usersStep above; docs/people.md).
  labSettings = {
    signups.can = [ "closed" ];
    timeZone = {
      # (Only with the service on: a unit with nothing but an environment
      # is refused, when apps.jellyfin.native turns it off.)
      native =
        app:
        { config, lib, ... }:
        lib.mkIf config.services.jellyfin.enable {
          systemd.services.jellyfin.environment.TZ = lib.mkDefault app.timeZone;
        };
      kubernetes = app: { env.TZ = app.timeZone; };
    };
    firstAdmin.defaults.name = "admin";
    # An account for each of the lab's users (usersStep above), on both
    # sides.
    users = {
      steps = userSteps;
      native =
        app:
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.services.jellyfin;
        in
        lib.mkIf cfg.enable {
          systemd.services.jellyfin-users = {
            description = "Make Jellyfin's accounts for the lab's users";
            after = [ "jellyfin.service" ];
            requires = [ "jellyfin.service" ];
            wantedBy = [ "multi-user.target" ];
            path = [
              pkgs.curl
              pkgs.jq
              pkgs.coreutils
              pkgs.gnugrep
            ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              TimeoutStartSec = "10min";
            };
            script = usersStep {
              inherit (app) users;
              adminName = app.firstAdmin.name;
              adminPasswordFile = app.firstAdmin.passwordFile;
              state = "${cfg.dataDir}/.nixlab-users";
            };
          };
        };
      kubernetes = app: {
        sidecars = [
          {
            name = "users";
            image = images.curl-jq;
            command = [
              "sh"
              "-c"
              ''
                while true; do
                  (
                    ${usersStep {
                      inherit (app) users;
                      adminName = app.firstAdmin.name;
                      adminPasswordFile = app.firstAdmin.passwordFile;
                      state = "${data.kubernetes}/.nixlab-users";
                    }}
                  ) || echo "jellyfin users: trying again in 5 minutes" >&2
                  sleep 300
                done
              ''
            ];
            securityContext = {
              allowPrivilegeEscalation = false;
              capabilities.drop = [ "ALL" ];
            };
            volumeMounts = [
              {
                name = "jellyfin-var-lib-jellyfin";
                mountPath = data.kubernetes;
              }
              {
                name = "secret-admin-account";
                mountPath = "/nixlab/secrets/admin-account";
                readOnly = true;
              }
            ]
            ++ lib.mapAttrsToList (_: u: {
              name = "secret-${u.secret}";
              mountPath = "/nixlab/secrets/${u.secret}";
              readOnly = true;
            }) app.users.people;
          }
        ];
      };
    };
  };
  volumes = {
    var-lib-jellyfin = data;
    inherit cache;
  };
  native = {
    inherit port;
    nixos = _: { services.jellyfin.enable = true; };
    # Its admin account at its first start (above), the password read with
    # LoadCredential. (Only with the service on: apps.jellyfin.native can
    # turn it off.)
    #
    # GPU transcoding: the NixOS module runs Jellyfin as its own user
    # (services.jellyfin.user, "jellyfin" by default), with no access to
    # /dev/dri. Add it to the groups that own the device nodes yourself:
    # apps.jellyfin.native.systemd.services.jellyfin.serviceConfig
    #   .SupplementaryGroups = [ "video" "render" ];
    extra =
      app:
      { config, pkgs, ... }:
      let
        cfg = config.services.jellyfin;
      in
      lib.mkIf cfg.enable {
        # No override needed: nixpkgs' own package is the release (version
        # above), the module's own default already.
        systemd.services.jellyfin.path = [
          pkgs.curl
          pkgs.coreutils
        ];
        systemd.services.jellyfin.serviceConfig = {
          LoadCredential = [ "admin-password:${app.firstAdmin.passwordFile}" ];
          ExecStartPre = [
            "${pkgs.writeShellScript "jellyfin-admin" (adminStep {
              command = [
                (lib.getExe cfg.package)
                "--datadir"
                cfg.dataDir
                "--configdir"
                cfg.configDir
                "--cachedir"
                cfg.cacheDir
                "--logdir"
                cfg.logDir
              ];
              inherit (cfg) dataDir configDir;
              inherit (app.firstAdmin) name;
              passwordFile = ''"$CREDENTIALS_DIRECTORY/admin-password"'';
            })}"
          ];
          # Its first start also runs its database's migrations.
          TimeoutStartSec = "15min";
        };
      };
  };
  # Its official image, as its own unprivileged user (uid 1000: its /config
  # and /cache are world-writable in the image, for any uid), with its data
  # at the paths above.
  #
  # Chosen over jellyfin-helm (its community Helm chart): the official
  # image is pinned and run the same way nixlab runs Vaultwarden's and
  # Uptime Kuma's, with no values of a chart's own to track; the chart adds
  # mainly GPU and multi-node knobs this entry deliberately leaves out
  # (below).
  #
  # GPU transcoding: left out here (it needs a device plugin or a
  # hostPath to the node's /dev/dri, and a node pinned: both per-cluster
  # choices, not a default). Add it through an override, e.g. with a device
  # plugin exposing gpu.intel.com/i915 (or similar):
  #   apps.jellyfin.kubernetes = {
  #     node = "<hostname>"; # the node with the GPU
  #     resources.limits."gpu.intel.com/i915" = 1;
  #   };
  # or, simpler and less isolated, a host device (runs the pod privileged):
  #   apps.jellyfin.kubernetes = { node = "<hostname>"; devices = [ "/dev/dri/renderD128" ]; };
  kubernetes = app: {
    image = images.jellyfin;
    runAsUser = 1000;
    container.securityContext.capabilities.drop = [ "ALL" ];
    container.securityContext.allowPrivilegeEscalation = false;
    initContainers = [
      {
        name = "admin";
        image = images.jellyfin;
        command = [
          "sh"
          "-c"
          (adminStep {
            command = [ "/jellyfin/jellyfin" ];
            dataDir = data.kubernetes;
            configDir = "${data.kubernetes}/config";
            inherit (app.firstAdmin) name passwordFile;
          })
        ];
        securityContext = {
          allowPrivilegeEscalation = false;
          capabilities.drop = [ "ALL" ];
        };
        volumeMounts = [
          {
            name = "jellyfin-var-lib-jellyfin";
            mountPath = data.kubernetes;
          }
          {
            name = "secret-admin-account";
            mountPath = "/nixlab/secrets/admin-account";
            readOnly = true;
          }
        ];
      }
    ];
  };
  # Media from the NAS (nas.enable, docs/nas.md): not wired up here. nixlab
  # has no mechanism yet for a Kubernetes pod to mount one of the NAS's
  # shares (natively, a node outside the NAS has none either: nixlab.app's
  # stateOn = "nas" is for an app's own state, not an existing library). A
  # follow-up: either an NFS-backed volume (a PersistentVolume of its own,
  # its share's export) added through apps.jellyfin.kubernetes.extraVolumes
  # and extraMounts (read-only), or, natively, an NFS mount of the share in
  # apps.jellyfin.native.fileSystems. Until then, point Jellyfin at a
  # library some other way (e.g. a path already on the node, bind-mounted
  # in through apps.jellyfin.kubernetes.extraMounts / .native).
  #
  # Both sides: the same port, the admin account made at the first start
  # (its setup wizard never open to others), and the port reached only
  # through the gateway (natively the module doesn't open its own firewall
  # port or serve it with nginx: the platform opens it to the gateway; on
  # Kubernetes no host port or host network, behind the namespace's
  # isolation).
  parity = {
    native =
      config:
      let
        svc = config.systemd.services.jellyfin.serviceConfig;
      in
      {
        inherit port;
        # Both sides the same release (version above): the parity check
        # fails when nixpkgs' own jellyfin and the image drift apart (fix
        # keeps the image's tag moving with it).
        inherit (config.services.jellyfin.package) version;
        adminSetup =
          if
            lib.any (lib.hasInfix "jellyfin-admin") (lib.toList (svc.ExecStartPre or [ ]))
            && lib.any (lib.hasPrefix "admin-password:") (lib.toList (svc.LoadCredential or [ ]))
          then
            "closed"
          else
            "open";
        reachedBy =
          if
            !config.networking.firewall.enable
            || config.services.jellyfin.openFirewall
            || lib.elem port config.networking.firewall.allowedTCPPorts
          then
            "anyone"
          else
            "gateway";
      };
    kubernetes =
      k:
      let
        inherit (k) args;
      in
      {
        inherit port version;
        adminSetup =
          if
            lib.any (c: lib.any (lib.hasInfix ".nixlab-admin") (c.command or [ ])) (args.initContainers or [ ])
          then
            "closed"
          else
            "open";
        reachedBy =
          if
            !(args.isolation or true)
            || (args.pod.hostNetwork or false)
            || lib.any (p: p ? hostPort) (args.container.ports or [ ])
          then
            "anyone"
          else
            "gateway";
      };
  };
  # Its own image's layout (data and cache above) needs no override: its
  # JELLYFIN_DATA_DIR default is /config itself (the volume root, same as
  # dataDir natively), its JELLYFIN_CACHE_DIR /cache, a separate volume.
  # LinuxServer's and hotio's own images are both popular and maintained,
  # but both set JELLYFIN_DATA_DIR one level deeper, /config/data (their
  # own s6-overlay init, same default on both), with the transcoding cache
  # at /config/cache: mapping var-lib-jellyfin straight at /config (as if
  # it were the official image) would import a tree with nothing at its
  # own root, Jellyfin seeing an empty dataDir and starting fresh instead
  # of with the real library.
  import = {
    alternatives = [
      "lscr.io/linuxserver/jellyfin"
      "ghcr.io/hotio/jellyfin"
    ];
    paths = {
      "lscr.io/linuxserver/jellyfin" = {
        var-lib-jellyfin = "/config/data";
        cache = "/config/cache";
      };
      "ghcr.io/hotio/jellyfin" = {
        var-lib-jellyfin = "/config/data";
        cache = "/config/cache";
      };
    };
  };
}
