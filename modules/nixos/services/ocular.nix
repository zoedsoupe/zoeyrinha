# Ocular, a self-hosted monthly budgeting and financial projection app running
# as a single OCI container (Go/BadgerDB backend "genesis" + internal Caddy
# serving the Vue frontend on container port 80 and proxying /api/*).
# tailnet-only by default: bind loopback and front it with a caddy.apps entry
# (e.g. finance.yby).
#
# plain HTTP on the tailnet requires `allowInsecure = true`; without it,
# genesis marks the auth cookie Secure and logins fail over non-HTTPS requests.
#
# secrets live in environmentFile (typically a sops-nix dotenv secret):
#   GENESIS_JWT_SECRET=<random 32+ byte secret>
#   GENESIS_CREATE_USERS=<user1!:pass1,user2:pass2>  # ! = admin; idempotent on restart
#
# note: usernames must be 3-32 chars matching ^[\w]{0,32}$ and passwords 8-64
# chars without ',' or ':'. once an admin exists, users can also be managed in
# the web UI (avoid running `genesis users` via docker exec while running, as
# BadgerDB holds an exclusive lock on /data/genesis).
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.ocular;
  containerUnit = "${config.virtualisation.oci-containers.backend}-ocular";
in {
  options.ocular = {
    enable = mkEnableOption "Ocular, a self-hosted monthly budgeting and forecasting app";

    image = mkOption {
      type = types.str;
      default = "ghcr.io/simonwep/ocular:v2.5.0";
      description = "OCI image for Ocular.";
    };

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Host address to bind the container HTTP port on.";
    };

    port = mkOption {
      type = types.port;
      default = 8080;
      description = "Host port forwarded to container port 80.";
    };

    dataDir = mkOption {
      type = types.path;
      default = "/zdata/ocular";
      description = "Host directory mounted at /data/genesis for Ocular's BadgerDB store.";
    };

    timezone = mkOption {
      type = types.str;
      default = "America/Sao_Paulo";
      description = "Container timezone (TZ).";
    };

    environmentFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Env file (typically a sops-nix secret) holding GENESIS_JWT_SECRET and optional GENESIS_CREATE_USERS.";
    };

    allowInsecure = mkOption {
      type = types.bool;
      default = false;
      description = "Allow auth cookies over plain HTTP (required on plain-HTTP tailnet deployments).";
    };

    jwtExpirationMinutes = mkOption {
      type = types.ints.positive;
      default = 10080;
      description = "JWT session cookie lifetime in minutes (tokens renew on authenticated requests; default 7 days).";
    };

    loginMaxAttempts = mkOption {
      type = types.ints.unsigned;
      default = 5;
      description = "Failed login attempts before temporary lockout (0 disables rate limiting).";
    };

    memoryLimit = mkOption {
      type = types.str;
      default = "256m";
      description = "Container memory cap passed via --memory.";
    };

    extraEnvironment = mkOption {
      type = types.attrsOf types.str;
      default = {};
      description = "Extra GENESIS_* environment variables merged into the container environment.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.virtualisation.docker.enable || config.virtualisation.podman.enable;
        message = "ocular requires a container runtime (set docker.enable = true).";
      }
    ];

    virtualisation.oci-containers.containers.ocular = {
      inherit (cfg) image;
      # upstream image binds container port 80 with Caddy and runs genesis as root
      ports = ["${cfg.listenAddress}:${toString cfg.port}:80"];
      volumes = ["${cfg.dataDir}:/data/genesis"];
      environment =
        {
          TZ = cfg.timezone;
          GENESIS_DB_PATH = "/data/genesis";
          GENESIS_JWT_TOKEN_EXPIRATION = toString cfg.jwtExpirationMinutes;
          GENESIS_JWT_COOKIE_ALLOW_HTTP = lib.boolToString cfg.allowInsecure;
          GENESIS_LOGIN_MAX_ATTEMPTS = toString cfg.loginMaxAttempts;
        }
        // cfg.extraEnvironment;
      environmentFiles = lib.optional (cfg.environmentFile != null) cfg.environmentFile;
      extraOptions = ["--memory=${cfg.memoryLimit}"];
    };

    # create and permission dataDir in preStart (after RequiresMountsFor mounts
    # the ZFS dataset) so a live nixos-rebuild switch adding a new dataset sets
    # permissions on the mounted dataset root rather than the underlying dir.
    systemd.services.${containerUnit} = {
      unitConfig.RequiresMountsFor = cfg.dataDir;
      preStart = lib.mkBefore ''
        mkdir -p ${lib.escapeShellArg cfg.dataDir}
        chown root:root ${lib.escapeShellArg cfg.dataDir}
        chmod 0750 ${lib.escapeShellArg cfg.dataDir}
      '';
    };
  };
}
