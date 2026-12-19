# ezBookkeeping, a self-hosted personal finance tracker running as an OCI
# container (SQLite3 + local filesystem storage). tailnet-only by default:
# bind loopback and front it with a caddy.apps entry (e.g. finance.yby).
#
# registration is disabled by default; create the initial account once after
# first boot:
#   sudo docker exec ezbookkeeping /ezbookkeeping/ezbookkeeping \
#     userdata user-add -n zoedsoupe -m <email> -i Zoey -p '<password>' -c BRL
#
# secrets live in environmentFile (typically a sops-nix dotenv secret):
#   EBK_SECURITY_SECRET_KEY=<random hex/base64>
#   EBK_MAIL_SMTP_USER=<stalwart user>         # when smtp.enable = true
#   EBK_MAIL_SMTP_PASSWD=<stalwart password>   # when smtp.enable = true
#   EBK_MAIL_FROM_ADDRESS=<sender address>     # optional if smtp.fromAddress is unset
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.ezbookkeeping;
  containerUnit = "${config.virtualisation.oci-containers.backend}-ezbookkeeping";
in {
  options.ezbookkeeping = {
    enable = mkEnableOption "ezBookkeeping, a self-hosted personal finance tracker";

    image = mkOption {
      type = types.str;
      default = "docker.io/mayswind/ezbookkeeping:2.2.0";
      description = "OCI image for ezBookkeeping.";
    };

    domain = mkOption {
      type = types.str;
      default = "finance.yby";
      description = "Hostname ezBookkeeping is reached at.";
    };

    scheme = mkOption {
      type = types.enum ["http" "https"];
      default = "http";
      description = "External URL scheme used to build EBK_SERVER_ROOT_URL.";
    };

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Host address to bind the container HTTP port on.";
    };

    port = mkOption {
      type = types.port;
      default = 8080;
      description = "Host port forwarded to container port 8080.";
    };

    dataDir = mkOption {
      type = types.path;
      default = "/zdata/ezbookkeeping";
      description = "Host directory holding data/ (SQLite DB) and storage/ (uploads).";
    };

    timezone = mkOption {
      type = types.str;
      default = "America/Sao_Paulo";
      description = "Container timezone (TZ).";
    };

    environmentFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Env file (typically a sops-nix secret) holding EBK_SECURITY_SECRET_KEY and SMTP credentials.";
    };

    enableRegistration = mkOption {
      type = types.bool;
      default = false;
      description = "Allow self-service account registration via the web UI.";
    };

    enableTwoFactor = mkOption {
      type = types.bool;
      default = true;
      description = "Allow users to enable TOTP two-factor authentication.";
    };

    enableMcp = mkOption {
      type = types.bool;
      default = false;
      description = "Expose ezBookkeeping's built-in MCP server.";
    };

    trustedProxyIps = mkOption {
      type = types.listOf types.str;
      default = [
        "127.0.0.0/8"
        "172.16.0.0/12"
        "100.64.0.0/10"
      ];
      description = "Proxy CIDRs trusted to supply X-Forwarded-For (loopback, Docker bridge NAT, tailnet CGNAT).";
    };

    memoryLimit = mkOption {
      type = types.str;
      default = "256m";
      description = "Container memory cap passed via --memory.";
    };

    smtp = {
      enable = mkEnableOption "SMTP email delivery for ezBookkeeping";

      host = mkOption {
        type = types.str;
        default = "mail.zeetech.io:465";
        description = "SMTP host:port (port 465 uses implicit TLS; 587 uses STARTTLS).";
      };

      fromAddress = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional sender address. Leave null to supply EBK_MAIL_FROM_ADDRESS in environmentFile.";
      };

      skipTlsVerify = mkOption {
        type = types.bool;
        default = false;
        description = "Skip TLS certificate verification when connecting to the SMTP server.";
      };
    };

    extraEnvironment = mkOption {
      type = types.attrsOf types.str;
      default = {};
      description = "Extra EBK_* environment variables merged into the container environment.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.virtualisation.docker.enable || config.virtualisation.podman.enable;
        message = "ezbookkeeping requires a container runtime (set docker.enable = true).";
      }
    ];

    virtualisation.oci-containers.containers.ezbookkeeping = {
      inherit (cfg) image;
      ports = ["${cfg.listenAddress}:${toString cfg.port}:8080"];
      volumes = [
        "${cfg.dataDir}/data:/ezbookkeeping/data"
        "${cfg.dataDir}/storage:/ezbookkeeping/storage"
      ];
      environment =
        {
          TZ = cfg.timezone;
          EBK_GLOBAL_MODE = "production";
          EBK_SERVER_PROTOCOL = "http";
          EBK_SERVER_HTTP_ADDR = "0.0.0.0";
          EBK_SERVER_HTTP_PORT = "8080";
          EBK_SERVER_DOMAIN = cfg.domain;
          EBK_SERVER_ROOT_URL = "${cfg.scheme}://${cfg.domain}/";
          EBK_DATABASE_TYPE = "sqlite3";
          EBK_DATABASE_DB_PATH = "data/ezbookkeeping.db";
          EBK_DATABASE_AUTO_UPDATE_DATABASE = "true";
          EBK_STORAGE_TYPE = "local_filesystem";
          EBK_STORAGE_LOCAL_FILESYSTEM_PATH = "storage/";
          # log to stdout/stderr only so docker's journald driver ships logs to
          # loki via alloy without duplicating files on disk
          EBK_LOG_MODE = "console";
          EBK_MCP_ENABLE_MCP = lib.boolToString cfg.enableMcp;
          EBK_SECURITY_TRUSTED_PROXY_IPS = lib.concatStringsSep "," cfg.trustedProxyIps;
          EBK_AUTH_ENABLE_INTERNAL_AUTH = "true";
          EBK_AUTH_ENABLE_TWO_FACTOR = lib.boolToString cfg.enableTwoFactor;
          EBK_USER_ENABLE_REGISTER = lib.boolToString cfg.enableRegistration;
          EBK_MAIL_ENABLE_SMTP = lib.boolToString cfg.smtp.enable;
        }
        // lib.optionalAttrs cfg.smtp.enable (
          {
            EBK_MAIL_SMTP_HOST = cfg.smtp.host;
            EBK_MAIL_SMTP_SKIP_TLS_VERIFY = lib.boolToString cfg.smtp.skipTlsVerify;
          }
          // lib.optionalAttrs (cfg.smtp.fromAddress != null) {
            EBK_MAIL_FROM_ADDRESS = cfg.smtp.fromAddress;
          }
        )
        // cfg.extraEnvironment;
      environmentFiles = lib.optional (cfg.environmentFile != null) cfg.environmentFile;
      extraOptions = ["--memory=${cfg.memoryLimit}"];
    };

    # the upstream image runs as non-root uid/gid 1000. create and own the host
    # dirs in preStart (after RequiresMountsFor mounts the ZFS dataset) rather
    # than systemd-tmpfiles, because on a live nixos-rebuild switch that adds a
    # new dataset, tmpfiles-resetup runs before the new mount unit starts and
    # leaves the mounted dataset root (and docker-created subdirs) as root:root.
    systemd.services.${containerUnit} = {
      unitConfig.RequiresMountsFor = cfg.dataDir;
      preStart = lib.mkBefore ''
        mkdir -p ${lib.escapeShellArg "${cfg.dataDir}/data"} ${lib.escapeShellArg "${cfg.dataDir}/storage"}
        chown 1000:1000 ${lib.escapeShellArg cfg.dataDir} ${lib.escapeShellArg "${cfg.dataDir}/data"} ${lib.escapeShellArg "${cfg.dataDir}/storage"}
        chmod 0750 ${lib.escapeShellArg cfg.dataDir} ${lib.escapeShellArg "${cfg.dataDir}/data"} ${lib.escapeShellArg "${cfg.dataDir}/storage"}
      '';
    };
  };
}
