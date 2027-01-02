{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  beamToolchain = pkgs.beam-overlay.mkToolchain {
    elixir.version = "1.20.5";
    erlang-otp.version = "29";
  };

  elementWeb = pkgs.element-web.override {
    conf = {
      brand = "solaria";
      default_theme = "dark";
      default_server_config = {
        "m.homeserver" = {
          base_url = "https://matrix.zeetech.io";
          server_name = "matrix.zeetech.io";
        };
      };
      permalink_prefix = "https://chat.zeetech.io";
    };
  };

  phoenixReleaseDefaults = {
    toolchain = beamToolchain;
    tailwindcss = null;
    nativeBuildInputs = [pkgs.pkg-config];
    env.CC_PRECOMPILER_PRECOMPILE_ONLY_LOCAL = "true";
    preConfigure = ''
      cat >> config/config.exs <<'EOF'
      config :elixir_make, force_build: [exqlite: true, lazy_html: true]
      EOF
    '';
  };

  pitacoRelease = pkgs.beam-overlay.mkPhoenixRelease (phoenixReleaseDefaults
    // {
      pname = "pitaco";
      version = "0.1.1";
      src = inputs.pitaco;
      mixDepsHash = "sha256-2/ZKd90+p0kYyEg/eLps7h2ijBW8m7FVYOjTahlkWfw=";
    });

  paintboxRelease = pkgs.beam-overlay.mkPhoenixRelease (phoenixReleaseDefaults
    // {
      pname = "paintbox";
      version = "0.1.0";
      src = inputs.paintbox;
      mixDepsHash = "sha256-LE21sKdjAXoi4KjPtPmU9dbHeqClmf4H2biNydkzX60=";
    });

  varandaRelease = pkgs.beam-overlay.mkMixRelease {
    toolchain = beamToolchain;
    pname = "varanda";
    version = "0.1.0";
    src = inputs.varanda;
    mixDepsHash = "sha256-/vSjEmxbNuVwfn/OSYQRRtgBVn6JFw3z+/JWDG5XqbI=";
  };

  varandaCatalog = pkgs.writeText "varanda-apps.json" (
    builtins.toJSON (
      builtins.fromJSON (builtins.readFile "${inputs.varanda}/priv/apps.json")
    )
  );

  # the pesque account that owns the knot. the first admin is the owner the
  # knot advertises to the appview, and Tangled's registration checks it, so it
  # has to be the account's real did:plc
  knotOwnerDid = "did:plc:4rt5dyqvarrbolr7qmfcbcsm";

  mkEnvSecret = name: restartUnits: {
    sopsFile = ../../secrets/yby/${name}.env;
    format = "dotenv";
    key = "";
    inherit restartUnits;
  };
in {
  imports = [
    ./hardware-configuration.nix
  ];

  networking.hostName = "yby";
  # zfs requires a hostid. changing this after first boot re-imports the pool
  # as a new dataset, so generate once: head -c4 /dev/urandom | od -An -tx1 | tr -d ' '
  networking.hostId = "3a5048f5";

  # wired only: yby has no wifi in use, so keep the 802.11 stack from loading.
  # NetworkManager (common.nix) still owns the wired NIC.
  boot.blacklistedKernelModules = ["cfg80211" "mac80211" "iwlwifi"];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.supportedFilesystems = ["zfs"];
  boot.zfs.forceImportRoot = false;
  # zdata lives on sda; without this only zroot is guaranteed to import, so
  # zdata's datasets never mount and the host drops into emergency mode
  boot.zfs.extraPools = ["zdata"];
  # cap ARC at 2GB: default is 50% of RAM and slow to release,
  # which on 8GB with mongodb running is an OOM waiting to happen
  boot.kernelParams = ["zfs.zfs_arc_max=2147483648"];

  # kexec a crash kernel at boot and force a panic on hard/soft lockups, so a
  # freeze lands in a dump-capture kernel with /proc/vmcore instead of hanging
  # dark. only fires on panics/lockups, never on a clean poweroff, and the
  # capture kernel drops to systemd rescue, so pulling the dump needs console.
  boot.crashDump = {
    enable = true;
    reservedMemory = "256M";
  };

  # headless: a phantom/shorted front-panel power switch must not take the host
  # down. a short press now does nothing (a >5s firmware hold still cuts power),
  # so shut down deliberately with `sudo poweroff` instead.
  services.logind.settings.Login.HandlePowerKey = "ignore";

  services.zfs.autoScrub.enable = true;
  services.zfs.autoSnapshot.enable = true;

  # intel igpu; kept headless for jellyfin/qsv transcoding later
  hardware.graphics.enable = true;

  # headless: SSH/tailnet only. flip niri on when a screen shows up, and set
  # noctalia.enable in home.nix with it
  niri.enable = false;
  nextcloud.enable = false;

  # private project memory: tailnet-only, with state on the sda pool. the
  # bearer token and OpenCode Go key are decrypted from secrets/yby.
  services.ai-memory = {
    enable = true;
    bind = "100.64.0.2";
    port = 49374;
    dataDir = "/zdata/ai-memory";
    environmentFile = config.sops.secrets.ai-memory.path;
    enableWeb = false;
    openFirewall = false;
    settings = {
      allowed_hosts = ["100.64.0.2" "localhost" "127.0.0.1" "::1"];
      llm_provider = "opencode";
      llm_model = "mimo-v2.6-flash";
      consolidate_on_session_end = true;
    };
  };

  sops = {
    age.keyFile = "/var/lib/sops-nix/keys.txt";
    age.sshKeyPaths = [];

    secrets = {
      ai-memory = mkEnvSecret "ai-memory" ["ai-memory.service"];
      beszel-agent = mkEnvSecret "beszel-agent" ["beszel-agent.service"];
      knot = mkEnvSecret "knot" ["knot-rs.service"];
      spindle-key = {
        sopsFile = ../../secrets/yby/spindle-key.pem;
        format = "binary";
        key = "";
        mode = "0400";
        restartUnits = ["spindle.service"];
      };
      leafwiki = mkEnvSecret "leafwiki" ["docker-leafwiki.service"];
      ocular = mkEnvSecret "ocular" ["docker-ocular.service"];
      vaultwarden = mkEnvSecret "vaultwarden" ["docker-vaultwarden.service"];
      blog = mkEnvSecret "blog" ["zoeyrinha-web.service"];
      tela = mkEnvSecret "tela" ["tela.service"];
      pitaco = mkEnvSecret "pitaco" ["pitaco.service"];
      paintbox = mkEnvSecret "paintbox" ["paintbox.service"];
      varanda = mkEnvSecret "varanda" ["varanda.service"];
      taina = mkEnvSecret "taina" ["taina.service"];
      quintal = mkEnvSecret "quintal" ["quintal.service"];
      pocket-id = mkEnvSecret "pocket-id" ["pocket-id.service"];
      "oauth2-proxy" = mkEnvSecret "oauth2-proxy" ["oauth2-proxy.service"];
      vikunja = mkEnvSecret "vikunja" ["vikunja.service"];
      kitchenowl = mkEnvSecret "kitchenowl" ["docker-kitchenowl.service"];
      stirling-pdf = mkEnvSecret "stirling-pdf" ["docker-stirling-pdf.service"];
      jhene-portfolio = mkEnvSecret "jhene-portifolio" ["docker-jhene-portfolio.service"];
      matrix-oidc = {
        sopsFile = ../../secrets/yby/matrix-oidc.yaml;
        format = "yaml";
        key = "";
        owner = "matrix-synapse";
        group = "matrix-synapse";
        mode = "0400";
        restartUnits = ["matrix-synapse.service"];
      };
      restic-r2 = mkEnvSecret "restic-r2" [];
      restic-peer = mkEnvSecret "restic-peer" [];

      "pesque/smtp-pass" = {
        sopsFile = ../../secrets/yby/pesque/smtp-pass;
        format = "binary";
        owner = "pesque";
        group = "pesque";
        mode = "0400";
        restartUnits = ["pesque.service"];
      };

      restic-server-htpasswd = {
        sopsFile = ../../secrets/yby/restic-server.htpasswd;
        format = "binary";
        owner = "restic";
        group = "restic";
        mode = "0400";
        restartUnits = ["restic-rest-server.service"];
      };

      cloudflared = {
        sopsFile = ../../secrets/yby/cloudflared.json;
        format = "binary";
        restartUnits = ["cloudflared-tunnel-yby.service"];
      };
    };
  };

  systemd.services.ai-memory = {
    after = ["tailscaled.service"];
    wants = ["tailscaled.service"];
    unitConfig.RequiresMountsFor = "/zdata/ai-memory";
  };

  # git forge: source of truth on the tailnet
  forgejo.enable = false;

  beszel.agent = {
    enable = true;
    hubUrl = "http://metrics.eveo";
    environmentFile = config.sops.secrets.beszel-agent.path;
    extraFilesystems = ["/zdata__zdata"];
    smartmon = true;
  };

  # ship this host's journal (services, docker, caddy access logs) to loki and
  # metrics to victoriametrics on eveo
  alloy = {
    enable = true;
    lokiUrl = "http://100.64.0.1:3100";
    metricsUrl = "http://100.64.0.1:8428";
  };

  # docker for OCI containers; state on the sda pool, container logs to the
  # journal for alloy
  docker = {
    enable = true;
    dataRoot = "/zdata/docker";
  };

  virtualisation.oci-containers = {
    backend = "docker";
    containers = {
      atuin = {
        image = "ghcr.io/atuinsh/atuin:18.24.4";
        cmd = ["start"];
        ports = ["127.0.0.1:8888:8888"];
        volumes = ["/zdata/atuin/config:/config"];
        environment = {
          ATUIN_HOST = "0.0.0.0";
          ATUIN_PORT = "8888";
          ATUIN_OPEN_REGISTRATION = "true";
          ATUIN_DB_URI = "sqlite:///config/atuin.db";
          RUST_LOG = "info,atuin_server=debug";
        };
      };

      # upstream only publishes the self-host client as latest, so pin the
      # multi-arch manifest. drawings live in browser storage, not on yby
      excalidraw = {
        image = "excalidraw/excalidraw@sha256:f7ee194addd607bf831d2af0f0a34463dd4225e426cf35199ef0b12a803398e9";
        ports = ["127.0.0.1:4015:80"];
      };

      # public through eveo's caddy over the tailnet. ADMIN_TOKEN, SMTP, etc.
      # are decrypted from secrets/yby/vaultwarden.env
      vaultwarden = {
        image = "ghcr.io/dani-garcia/vaultwarden:1.37.5-alpine";
        ports = ["100.64.0.2:8222:80"];
        volumes = ["/zdata/vaultwarden:/data"];
        environment = {
          DOMAIN = "https://vault.zeetech.io";
          SIGNUPS_ALLOWED = "false";
          # caddy forwards the client ip; only eveo may supply that header
          IP_HEADER = "X-Forwarded-For";
          IP_HEADER_TRUSTED_PROXIES = "100.64.0.1/32";
          TZ = "America/Sao_Paulo";
        };
        environmentFiles = [config.sops.secrets.vaultwarden.path];
      };

      kitchenowl = {
        image = "tombursch/kitchenowl:v0.9.1";
        ports = ["127.0.0.1:4017:8080"];
        volumes = ["/zdata/kitchenowl:/data"];
        environment = {
          FRONT_URL = "https://recipes.zeetech.io";
          OIDC_ISSUER = "https://id.zeetech.io";
          OPEN_REGISTRATION = "false";
          DISABLE_ONBOARDING = "true";
          DISABLE_USERNAME_PASSWORD_LOGIN = "true";
          TZ = "America/Sao_Paulo";
        };
        environmentFiles = [config.sops.secrets.kitchenowl.path];
        extraOptions = ["--memory=1g"];
      };

      # The native nixpkgs package strips the authentication module. The
      # official image keeps OIDC and local admin login available.
      stirling-pdf = {
        image = "stirlingtools/stirling-pdf:3.2.2";
        ports = ["127.0.0.1:4018:8080"];
        volumes = ["/zdata/stirling-pdf:/configs"];
        environment = {
          PUID = "1000";
          PGID = "1000";
          SECURITY_ENABLELOGIN = "true";
          SECURITY_LOGINMETHOD = "all";
          SECURITY_OAUTH2_ENABLED = "true";
          SECURITY_OAUTH2_ISSUER = "https://id.zeetech.io";
          SECURITY_OAUTH2_PROVIDER = "pocketid";
          SECURITY_OAUTH2_AUTOCREATEUSER = "true";
          SECURITY_OAUTH2_BLOCKREGISTRATION = "false";
          SECURITY_OAUTH2_USEASUSERNAME = "email";
          SECURITY_OAUTH2_SCOPES = "openid, profile, email";
          SECURITY_OAUTH2_REDIRECTBASEURL = "https://pdf.zeetech.io";
          STORAGE_ENABLED = "false";
          SYSTEM_FILEUPLOADLIMIT = "100MB";
          TZ = "America/Sao_Paulo";
        };
        environmentFiles = [config.sops.secrets.stirling-pdf.path];
        extraOptions = ["--memory=4g" "--cpus=2"];
      };

      jhene-portfolio = {
        image = "ghcr.io/user-jhe/portifolio:latest";
        ports = ["127.0.0.1:4023:4000"];
        volumes = ["/zdata/jhene-portfolio:/data"];
        environment = {
          PHX_HOST = "jhene.fot.br";
          DATABASE_PATH = "/data/portfolio.db";
          STORAGE_DIR = "/data/uploads";
          OIDC_ISSUER = "https://id.zeetech.io";
          OIDC_REDIRECT_URI = "https://jhene.fot.br/auth/oidc/callback";
          ADMIN_EMAILS = "jhenifermendesj@gmail.com,zoey@zeetech.io";
          R2_BUCKET = "jhene-portfolio";
          SMTP_HOST = "mail.zeetech.io";
          SMTP_PORT = "587";
          SMTP_FROM_EMAIL = "portfolio@jhene.fot.br";
          SMTP_FROM_NAME = "jhene fotografia";
          NOTIFY_EMAIL = "jhenifermendesj@gmail.com";
          TZ = "America/Sao_Paulo";
        };
        environmentFiles = [config.sops.secrets.jhene-portfolio.path];
      };
    };
  };

  systemd.tmpfiles.rules = [
    "d /zdata/atuin/config 0750 1000 1000 - -"
    "d /zdata/vaultwarden 0750 root root - -"
    "d /zdata/kitchenowl 0750 1000 1000 - -"
    "d /zdata/stirling-pdf 0750 1000 1000 - -"
    "d /zdata/jhene-portfolio 0750 1000 1000 - -"
    "d /zdata/jhene-portfolio/uploads 0750 1000 1000 - -"
    "d /var/lib/matrix-synapse 0750 matrix-synapse matrix-synapse - -"
    "L+ /var/lib/spindle/images/nixos - - - - ${inputs.tangled.packages.x86_64-linux.spindle-nixos-image}"
  ];

  # monthly budgeting and financial projection (replaces ezbookkeeping):
  # tailnet-only behind caddy (http://finance.yby), BadgerDB on zdata.
  # plain http over wireguard requires allowInsecure so auth cookies work.
  ocular = {
    enable = true;
    port = 8080;
    dataDir = "/zdata/ocular";
    environmentFile = config.sops.secrets.ocular.path;
    allowInsecure = true;
  };

  # self-hosted markdown wiki (replaces siyuan), public at docs.zeetech.io
  leafwiki = {
    enable = true;
    domain = "docs.zeetech.io";
    scheme = "https";
    port = 8081;
    dataDir = "/zdata/leafwiki";
    environmentFile = config.sops.secrets.leafwiki.path;
    allowInsecure = false;
    publicAccess = true;
    adminUsername = "zoedsoupe";
    adminEmail = "zoey@zeetech.io";
  };

  # self-hosted atproto PDS, built from the release in the pesque flake
  services.beam.containers.pesque = {
    enable = true;
    image = "ghcr.io/zeeetech/pesque:1.24.0";
    uid = 991;
    gid = 989;
    dataDir = "/zdata/pesque";
    requiredMounts = ["/zdata"];
    port = 4000;
    listenAddress = "100.64.0.2";
  };

  services.pesque = {
    mode = "multi";
    crawler = ["https://bsky.network"];
    scheme = "https";
    hostname = "pds.zeetech.io";
    handleDomains = ["zeetech.io" "quintal.blog.br"];
    smtpPasswordFile = config.sops.secrets."pesque/smtp-pass".path;
    settings = {
      email_delivery = "smtp";
      email_from = "pds@zeetech.io";
      smtp_host = "mail.zeetech.io";
      smtp_username = "pds@zeetech.io";
      blob_upload_limit = "104857600";
      admin_dids = knotOwnerDid;
      default_appview = "did:web:api.bsky.app#bsky_appview";
      # eveo's caddy forwards the real client ip over the tailnet (100.64.0.1);
      # include docker bridge nat so X-Forwarded-For is honored instead of
      # collapsing every relay onto one firehose/rate-limit bucket
      trusted_proxies = "127.0.0.1, ::1, 100.64.0.1/32, 172.16.0.0/12";
      firehose_global_connection_limit = "32";
    };
  };

  # self-hosted tangled knot: a git server whose auth layer is the atproto
  # social graph. state (repos + sealed keys) on the sda pool for zfs
  # snapshots, which the vps has none of. yby has no inbound path, so caddy on
  # eveo fronts the http api and a tcp relay there carries git-over-ssh.
  services.tangled.knot-rs = {
    enable = true;
    stateDir = "/zdata/knot";
    # eveo is the only thing that reaches it, and only over the tailnet
    openFirewall = false;
    environmentFile = config.sops.secrets.knot.path;
    settings = {
      server = {
        hostname = "knot.zeetech.io";
        admins = [knotOwnerDid];
        # wildcard bind: the unit runs under PrivateUsers, which cannot bind a
        # specific address. the firewall keeps this tailnet-only regardless
        listen_addr = "[::]:5555";
        # knot2's default ssh port; the eveo relay republishes it publicly
        ssh_listen_addr = "[::]:2222";
      };
      contact.email = "zoey@zeetech.io";
      atproto.plc_directory = "https://plc.directory";
      # eveo is the only trusted proxy, and it connects from the tailnet cgnat
      # range; anything else is rate-limited by its real address
      xrpc = {
        trusted_proxy_header = "x-forwarded-for";
        trusted_proxies = ["100.64.0.0/10"];
      };
      # github and forgejo are sha1, and sha1/sha256 repos cannot push or fetch
      # between each other, so stay sha1 or the mirror plan breaks
      git.object_format = "sha1";
      # lfs on, same as forgejo
      lfs.store_path = "/zdata/knot/lfs";
      # no tls on the knot itself: caddy terminates it. a plain tcp frontend
      # can't proxy quic, so http3 would just bind an unreachable udp port
      tls.http3 = false;
    };
  };

  # self-hosted CI for repos that select did:web:spindle.zeetech.io. closed
  # admission and one small microvm at a time keep untrusted jobs bounded on
  # this 8GB host; eveo proxies the public API over the tailnet.
  services.tangled.spindle = {
    enable = true;
    keyPath = config.sops.secrets.spindle-key.path;
    contact.email = "zoey@zeetech.io";
    server = {
      hostname = "spindle.zeetech.io";
      owner = knotOwnerDid;
      listenAddr = "100.64.0.2:6555";
      maxJobCount = 1;
    };
    artifactStores = {
      disk.dir = "/var/lib/spindle/artifacts";
      s3.bucket = "";
    };
    pipelines.microvm.limits = {
      total = {
        memoryMiB = 2048;
        vcpus = 2;
        diskMiB = 20480;
      };
      workflow = {
        memoryMiB = 2048;
        vcpus = 2;
        diskMiB = 20480;
      };
    };
  };

  # Community identity and apps. Public signups stay closed: Pocket ID issues
  # single-use signup links, and each app creates the local account after OIDC.
  services.pocket-id = {
    enable = true;
    dataDir = "/zdata/pocket-id";
    environmentFile = config.sops.secrets.pocket-id.path;
    settings = {
      APP_URL = "https://id.zeetech.io";
      HOST = "127.0.0.1";
      PORT = "1411";
      DB_CONNECTION_STRING = "/zdata/pocket-id/data/pocket-id.db";
      TRUST_PROXY = true;
      ANALYTICS_DISABLED = true;
      ALLOW_USER_SIGNUPS = "withToken";
    };
  };

  # forward-auth for apps without native OIDC. any Pocket ID account is
  # accepted; whitelist-domain only restricts post-login redirects.
  services.oauth2-proxy = {
    enable = true;
    provider = "oidc";
    keyFile = config.sops.secrets."oauth2-proxy".path;
    oidcIssuerUrl = "https://id.zeetech.io";
    redirectURL = "https://auth.zeetech.io/oauth2/callback";
    httpAddress = "http://127.0.0.1:4180";
    scope = "openid email profile groups";
    email.domains = ["*"];
    cookie.domain = ".zeetech.io";
    cookie.secure = true;
    setXauthrequest = true;
    reverseProxy = true;
    trustedProxyIP = ["127.0.0.1/32"];
    extraConfig."whitelist-domain" = ".zeetech.io";
  };

  services.vikunja = {
    enable = true;
    frontendScheme = "https";
    frontendHostname = "tasks.zeetech.io";
    address = "127.0.0.1";
    port = 3456;
    environmentFiles = [config.sops.secrets.vikunja.path];
    settings = {
      service = {
        enableregistration = false;
        timezone = "America/Sao_Paulo";
      };
      auth = {
        local.enabled = false;
        openid = {
          enabled = true;
          providers.pocketid = {
            name = "Pocket ID";
            authurl = "https://id.zeetech.io";
          };
        };
      };
    };
  };

  # Synapse requires PostgreSQL in production; SQLite is fine for the other
  # community apps at this scale. The nightly dump is included in Restic.
  # Synapse requires C collation. initialScript runs before the postgres
  # module's ensureUsers, which assigns database ownership afterwards.
  services.postgresql.initialScript = pkgs.writeText "matrix-synapse-init.sql" ''
    SELECT $$CREATE DATABASE "matrix-synapse" TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C'$$
    WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'matrix-synapse') \gexec
  '';

  postgres = {
    enable = true;
    databases = ["matrix-synapse"];
    users = [
      {
        name = "matrix-synapse";
        ensureDBOwnership = true;
      }
    ];
  };

  services.postgresqlBackup = {
    enable = true;
    databases = ["matrix-synapse"];
    location = "/var/backup/postgresql";
    startAt = "*-*-* 01:15:00";
  };

  services.matrix-synapse = {
    enable = true;
    # OIDC lives in extraConfigFiles, so automatic extra detection cannot see it.
    extras = ["oidc"];
    extraConfigFiles = [config.sops.secrets.matrix-oidc.path];
    settings = {
      server_name = "matrix.zeetech.io";
      public_baseurl = "https://matrix.zeetech.io/";
      enable_registration = false;
      database = {
        name = "psycopg2";
        args = {
          database = "matrix-synapse";
          user = "matrix-synapse";
        };
      };
      listeners = [
        {
          port = 8008;
          bind_addresses = ["127.0.0.1"];
          type = "http";
          tls = false;
          x_forwarded = true;
          resources = [
            {
              names = ["client" "federation"];
              compress = false;
            }
          ];
        }
      ];
    };
  };

  # Element is static; only its local Caddy listener is needed in addition to
  # the package. Public traffic arrives through the Cloudflare tunnel.
  services.caddy.virtualHosts."http://chat.zeetech.io:4019" = {
    extraConfig = ''
      root * ${elementWeb}
      encode zstd gzip
      file_server
      header {
        -Server
        Referrer-Policy strict-origin-when-cross-origin
        X-Content-Type-Options nosniff
      }
    '';
  };

  # Static affective archive site built via flake input (Vite + React).
  services.caddy.virtualHosts."http://arquivo.jhene.fot.br:4024" = {
    extraConfig = ''
      root * ${inputs.arquivo-jhene.packages.${pkgs.stdenv.hostPlatform.system}.default}
      encode zstd gzip
      try_files {path} /index.html
      file_server
      header {
        -Server
        Referrer-Policy strict-origin-when-cross-origin
        X-Content-Type-Options nosniff
      }
    '';
  };

  # oauth2-proxy forward-auth for apps without native OIDC. any Pocket ID
  # account is accepted; no allowed-groups restriction is set.
  services.caddy.virtualHosts."http://draw.zeetech.io:4021" = {
    extraConfig = ''
      log
      forward_auth 127.0.0.1:4180 {
        uri /oauth2/auth
        header_up X-Forwarded-Method {http.request.method}
        header_up X-Forwarded-Uri {http.request.uri}
        copy_headers X-Auth-Request-User X-Auth-Request-Email
      }
      reverse_proxy 127.0.0.1:4015
      header {
        -Server
        X-Content-Type-Options nosniff
        Referrer-Policy strict-origin-when-cross-origin
      }
    '';
  };

  services.caddy.virtualHosts."http://docs.zeetech.io:4022" = {
    extraConfig = ''
      log
      forward_auth 127.0.0.1:4180 {
        uri /oauth2/auth
        header_up X-Forwarded-Method {http.request.method}
        header_up X-Forwarded-Uri {http.request.uri}
        copy_headers X-Auth-Request-User X-Auth-Request-Email
      }
      reverse_proxy 127.0.0.1:8081
      header {
        -Server
        X-Content-Type-Options nosniff
        Referrer-Policy strict-origin-when-cross-origin
      }
    '';
  };

  systemd.services = {
    pocket-id = {
      unitConfig.RequiresMountsFor = "/zdata/pocket-id";
      # ZFS mounts cover the directory prepared by tmpfiles during activation.
      # Repair ownership only after RequiresMountsFor has satisfied the mount.
      serviceConfig.ExecStartPre = [
        "+${pkgs.coreutils}/bin/install -d -m 0755 -o pocket-id -g pocket-id /zdata/pocket-id/data"
      ];
    };
    vikunja = {
      unitConfig.RequiresMountsFor = "/var/lib/vikunja";
      serviceConfig = {
        # DynamicUser tries to migrate a mounted public StateDirectory into
        # /var/lib/private and fails with EBUSY. A fixed service account also
        # gives the SQLite files stable ownership across rebuilds.
        DynamicUser = lib.mkForce false;
        User = "vikunja";
        Group = "vikunja";
        ExecStartPre = [
          "+${pkgs.coreutils}/bin/install -d -m 0755 -o vikunja -g vikunja /var/lib/vikunja"
        ];
      };
    };
    docker-kitchenowl.unitConfig.RequiresMountsFor = "/zdata/kitchenowl";
    docker-stirling-pdf.unitConfig.RequiresMountsFor = "/zdata/stirling-pdf";
    postgresqlBackup-matrix-synapse = {
      unitConfig.RequiresMountsFor = "/var/backup/postgresql";
      serviceConfig.ExecStartPre = [
        "+${pkgs.coreutils}/bin/install -d -m 0750 -o postgres -g postgres /var/backup/postgresql"
      ];
    };
    matrix-synapse = {
      unitConfig.RequiresMountsFor = "/var/lib/matrix-synapse";
      serviceConfig.ExecStartPre = lib.mkBefore [
        "+${pkgs.coreutils}/bin/install -d -m 0750 -o matrix-synapse -g matrix-synapse /var/lib/matrix-synapse"
      ];
    };
  };

  users.users.vikunja = {
    isSystemUser = true;
    group = "vikunja";
    home = "/var/lib/vikunja";
  };
  users.groups.vikunja = {};

  # personal Phoenix apps fronted by the cloudflare tunnel below; secrets are
  # decrypted from secrets/yby (see SECRETS.md), never stored in plaintext
  services.beam.containers.zoeyrinha-web = {
    enable = true;
    image = "ghcr.io/zoedsoupe/zoeyrinha-web:0.4.0";
    uid = 993;
    gid = 993;
    port = 4010;
    environmentFiles = [config.sops.secrets.blog.path];
  };
  services.zoeyrinha-web.hostname = "zoedsoupe.zeetech.io";

  services.beam.containers.tela = {
    enable = true;
    image = "ghcr.io/zoedsoupe/tela:0.4.0";
    uid = 994;
    gid = 994;
    dataDir = "/zdata/tela";
    requiredMounts = ["/zdata"];
    port = 4013;
    environment = {
      PHX_SERVER = "true";
      PHX_HOST = "tela.zeetech.io";
      PORT = "4013";
      DATABASE_PATH = "/data/tela.db";
      UPLOADS_DIR = "/data/uploads";
      RELEASE_DISTRIBUTION = "none";
    };
    environmentFiles = [config.sops.secrets.tela.path];
  };

  services.beam.apps = {
    pitaco = {
      enable = true;
      package = pitacoRelease;
      command = "bin/server";
      stateDir = "/zdata/pitaco";
      environment = {
        PHX_SERVER = "true";
        PHX_HOST = "pitaco.zeetech.io";
        PORT = "4011";
        DATABASE_PATH = "/zdata/pitaco/pitaco.db";
        RELEASE_DISTRIBUTION = "none";
        RELEASE_COOKIE = "pitaco";
        RELEASE_NODE = "palpite@127.0.0.1";
      };
      environmentFiles = [config.sops.secrets.pitaco.path];
    };

    paintbox = {
      enable = true;
      package = paintboxRelease;
      command = "bin/server";
      environment = {
        PHX_SERVER = "true";
        PHX_HOST = "paintbox.zeetech.io";
        PORT = "4012";
        RELEASE_DISTRIBUTION = "none";
        RELEASE_COOKIE = "paintbox";
        RELEASE_NODE = "paintbox@127.0.0.1";
      };
      environmentFiles = [config.sops.secrets.paintbox.path];
    };

    varanda = {
      enable = true;
      package = varandaRelease;
      command = "bin/varanda start";
      environment = {
        PUBLIC_URL = "https://varanda.zeetech.io";
        PORT = "4020";
        CATALOG_PATH = "${varandaCatalog}";
        RELEASE_DISTRIBUTION = "none";
        RELEASE_COOKIE = "varanda";
      };
      environmentFiles = [config.sops.secrets.varanda.path];
    };
  };

  # The shared OCI image carries the release and its native dependencies. The
  # public hostname still needs a Cloudflare zone before ingress can be enabled.
  services.beam.containers.quintal = {
    enable = true;
    image = "ghcr.io/zoedsoupe/quintal:1.3.0";
    port = 4016;
    uid = 992;
    gid = 992;
    dataDir = "/zdata/quintal";
    requiredMounts = ["/zdata" "/zdata/backups"];
    environmentFiles = [config.sops.secrets.quintal.path];
  };
  services.quintal.hostname = "quintal.blog.br";

  # taina, the community private-cloud server: tailnet-only. the sqlite db
  # lives on the sda pool; blobs and backups stay on their own datasets. the
  # session key lives outside the data dataset, decrypted from secrets/yby
  # like knot's and the phoenix apps' secrets (see SECRETS.md).
  services.beam.containers.taina = {
    enable = true;
    image = "ghcr.io/taina-labs/taina:v0.16.0";
    uid = 989;
    gid = 987;
    port = 4014;
    listenAddress = "100.64.0.2";
    dataDir = "/zdata/taina";
    requiredMounts = ["/zdata"];
    environmentFiles = [config.sops.secrets.taina.path];
  };

  services.taina = {
    hostname = "solaria.taina.dev.br";
    scheme = "https";
    storageDir = "/zdata/ybira";
    backupDir = "/zdata/backups";
    maxBlobSize = 2 * 1024 * 1024 * 1024;
    maxConcurrentUploads = 5;
    updateCheck = true;
    backup = {
      enable = true;
      schedule = "0 2 * * 0";
      keepLast = 2;
      maxAgeDays = 5;
    };
  };

  # warn before the sda data disk (spinning rust) dies; smartctl for manual checks
  services.smartd.enable = true;
  environment.systemPackages = with pkgs; [age smartmontools sops];

  zfsDatasets = {
    # "zroot/forgejo" = "/var/lib/forgejo";
    "zdata/pesque" = "/zdata/pesque";
    "zdata/ai-memory" = "/zdata/ai-memory";
    "zdata/pitaco" = "/zdata/pitaco";
    "zdata/quintal" = "/zdata/quintal";
    "zdata/taina" = "/zdata/taina";
    "zdata/ybira" = "/zdata/ybira";
    "zdata/backups" = "/zdata/backups";
    "zdata/knot" = "/zdata/knot";
    "zdata/spindle" = "/var/lib/spindle";
    "zdata/docker" = "/zdata/docker";
    "zdata/atuin" = "/zdata/atuin";
    "zdata/leafwiki" = "/zdata/leafwiki";
    "zdata/ocular" = "/zdata/ocular";
    "zdata/pocket-id" = "/zdata/pocket-id";
    "zdata/vikunja" = "/var/lib/vikunja";
    "zdata/kitchenowl" = "/zdata/kitchenowl";
    "zdata/stirling-pdf" = "/zdata/stirling-pdf";
    "zdata/matrix-synapse" = "/var/lib/matrix-synapse";
    "zdata/postgresql-backup" = "/var/backup/postgresql";
    "zdata/vaultwarden" = "/zdata/vaultwarden";
    "zdata/tela" = "/zdata/tela";
    "zdata/jhene-portfolio" = "/zdata/jhene-portfolio";
    "zdata/backups-eveo" = "/zdata/backups-eveo";
  };

  # 3-2-1 backups: Tier 1 + Tier 2 to eveo (append-only REST over tailnet) and
  # Cloudflare R2 (per-host bucket). SQLite DBs are dumped online with `.backup`
  # before each run; live DB/WAL/SHM files are excluded automatically.
  backup = {
    enable = true;
    paths = [
      "/zdata/pesque"
      "/zdata/vaultwarden"
      "/zdata/leafwiki"
      "/zdata/ocular"
      "/zdata/ai-memory"
      "/zdata/pocket-id"
      "/var/lib/vikunja"
      "/zdata/kitchenowl"
      "/zdata/stirling-pdf"
      "/var/lib/matrix-synapse"
      "/var/backup/postgresql"
      "/zdata/knot"
      "/var/lib/spindle"
      "/zdata/tela"
      "/zdata/pitaco"
      "/zdata/quintal"
      "/zdata/atuin/config"
      "/zdata/jhene-portfolio"
    ];
    exclude = [
      "/zdata/pesque/pesque.sock"
      "/zdata/pesque/pesque-backup-*.tar.gz"
      "/zdata/pesque/.ash_history"
      "/zdata/vaultwarden/icon_cache"
      "/zdata/vaultwarden/tmp"
      "/zdata/leafwiki/search.db*"
      "/zdata/leafwiki/links.db*"
      "/zdata/leafwiki/tags.db*"
      "/zdata/leafwiki/properties.db*"
      "/zdata/leafwiki/sessions.db*"
      "/zdata/leafwiki/email_tokens.db*"
      "/zdata/ocular/LOCK"
      "/zdata/ai-memory/models"
      "/zdata/ai-memory/logs"
      # Stirling writes verified SQL exports to backup/db daily. Do
      # not rely on copying the live H2 database while PDF jobs are running.
      "/zdata/stirling-pdf/stirling-pdf-DB*"
      "/zdata/stirling-pdf/heap_dumps"
    ];
    sqliteDbs = {
      pesque = "/zdata/pesque/pesque.db";
      vaultwarden = "/zdata/vaultwarden/db.sqlite3";
      leafwiki-users = "/zdata/leafwiki/users.db";
      leafwiki-favorites = "/zdata/leafwiki/favorites.db";
      leafwiki-usersettings = "/zdata/leafwiki/usersettings.db";
      leafwiki-api-keys = "/zdata/leafwiki/api_keys.db";
      leafwiki-share-links = "/zdata/leafwiki/share_links.db";
      ai-memory = "/zdata/ai-memory/db/memory.sqlite";
      tela = "/zdata/tela/tela.db";
      pitaco = "/zdata/pitaco/pitaco.db";
      quintal = "/zdata/quintal/quintal.db";
      atuin = "/zdata/atuin/config/atuin.db";
      spindle = "/var/lib/spindle/spindle.db";
      pocket-id = "/zdata/pocket-id/data/pocket-id.db";
      vikunja = "/var/lib/vikunja/vikunja.db";
      kitchenowl = "/zdata/kitchenowl/database.db";
      jhene-portfolio = "/zdata/jhene-portfolio/portfolio.db";
    };
    targets = {
      peer = {
        environmentFile = config.sops.secrets.restic-peer.path;
        timerConfig = {
          OnCalendar = "03:00";
          RandomizedDelaySec = "15m";
          Persistent = true;
        };
      };
      r2 = {
        environmentFile = config.sops.secrets.restic-r2.path;
        timerConfig = {
          OnCalendar = "03:30";
          RandomizedDelaySec = "15m";
          Persistent = true;
        };
        pruneOpts = [
          "--keep-daily 7"
          "--keep-weekly 4"
          "--keep-monthly 6"
        ];
        checkOpts = ["--read-data-subset=5%"];
      };
    };

    # receive eveo's append-only cross-backups on a dedicated ZFS dataset
    server = {
      enable = true;
      listenAddress = "100.64.0.2:8000";
      dataDir = "/zdata/backups-eveo";
      htpasswdFile = config.sops.secrets.restic-server-htpasswd.path;
    };
  };

  systemd.services.restic-rest-server.unitConfig.RequiresMountsFor = "/zdata/backups-eveo";

  # tailnet-facing reverse proxy
  caddy = {
    enable = true;
    apps = {
      "git.yby" = "127.0.0.1:3000";
      "atuin.yby" = "127.0.0.1:8888";
      "draw.yby" = "127.0.0.1:4015";
      "docs.yby" = "127.0.0.1:8081";
      "finance.yby" = "127.0.0.1:8080";
    };
  };

  # PDS + taina + tangled knot/spindle + vaultwarden + ai-memory + restic-rest-server ports
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [4000 4014 5555 6555 2222 8000 8222 49374];

  # public ingress tunneled through cloudflare: no inbound port, no home ip;
  # cloudflare terminates tls.
  cloudflared = {
    enable = true;
    credentialsFile = config.sops.secrets.cloudflared.path;
    apps = {
      "zoedsoupe.zeetech.io" = "http://localhost:4010";
      "pitaco.zeetech.io" = "http://localhost:4011";
      "paintbox.zeetech.io" = "http://localhost:4012";
      "tela.zeetech.io" = "http://localhost:4013";
      "quintal.blog.br" = "http://localhost:4016";
      "id.zeetech.io" = "http://localhost:1411";
      "tasks.zeetech.io" = "http://localhost:3456";
      "recipes.zeetech.io" = "http://localhost:4017";
      "pdf.zeetech.io" = "http://localhost:4018";
      "chat.zeetech.io" = "http://localhost:4019";
      "matrix.zeetech.io" = "http://localhost:8008";
      "auth.zeetech.io" = "http://localhost:4180";
      "draw.zeetech.io" = "http://localhost:4021";
      "docs.zeetech.io" = "http://localhost:4022";
      "varanda.zeetech.io" = "http://localhost:4020";
      "jhene.fot.br" = "http://localhost:4023";
      "arquivo.jhene.fot.br" = "http://localhost:4024";
    };
  };

  system.stateVersion = "26.05";
}
