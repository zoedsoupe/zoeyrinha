# LeafWiki, a self-hosted Markdown wiki running as an OCI container (Markdown
# tree + assets on disk, SQLite for users/favorites/settings and derived
# search/link indexes). tailnet-only by default: bind loopback and front it
# with a caddy.apps entry (e.g. docs.yby).
#
# plain HTTP on the tailnet requires `allowInsecure = true`; without it,
# LeafWiki refuses to issue auth cookies over non-HTTPS requests.
#
# secrets live in environmentFile (typically a sops-nix dotenv secret):
#   LEAFWIKI_JWT_SECRET=<random 32+ byte secret>
#   LEAFWIKI_ADMIN_PASSWORD=<initial admin password, min 8 chars; first boot only>
#   LEAFWIKI_TOTP_ENCRYPTION_KEY=<optional 32+ byte secret to enable 2FA>
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.leafwiki;
  containerUnit = "${config.virtualisation.oci-containers.backend}-leafwiki";
in {
  options.leafwiki = {
    enable = mkEnableOption "LeafWiki, a self-hosted Markdown wiki";

    image = mkOption {
      type = types.str;
      default = "ghcr.io/perber/leafwiki:v0.15.2";
      description = "OCI image for LeafWiki.";
    };

    domain = mkOption {
      type = types.str;
      default = "docs.yby";
      description = "Hostname LeafWiki is reached at.";
    };

    scheme = mkOption {
      type = types.enum ["http" "https"];
      default = "http";
      description = "External URL scheme used to build LEAFWIKI_PUBLIC_URL.";
    };

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Host address to bind the container HTTP port on.";
    };

    port = mkOption {
      type = types.port;
      default = 8081;
      description = "Host port forwarded to container port 8080.";
    };

    dataDir = mkOption {
      type = types.path;
      default = "/zdata/leafwiki";
      description = "Host directory mounted at /app/data for Markdown pages, assets, and SQLite stores.";
    };

    timezone = mkOption {
      type = types.str;
      default = "America/Sao_Paulo";
      description = "Container timezone (TZ).";
    };

    environmentFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Env file (typically a sops-nix secret) holding LEAFWIKI_JWT_SECRET and LEAFWIKI_ADMIN_PASSWORD.";
    };

    allowInsecure = mkOption {
      type = types.bool;
      default = false;
      description = "Allow auth cookies over plain HTTP (required on plain-HTTP tailnet deployments).";
    };

    publicAccess = mkOption {
      type = types.bool;
      default = false;
      description = "Allow unauthenticated read access to the wiki.";
    };

    adminUsername = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Initial admin username (only consumed on first boot when no admin exists).";
    };

    adminEmail = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Initial admin email (only consumed on first boot when no admin exists).";
    };

    enableRevision = mkOption {
      type = types.bool;
      default = true;
      description = "Enable page revision history.";
    };

    enableLinkRefactor = mkOption {
      type = types.bool;
      default = true;
      description = "Enable automatic link refactoring when moving/renaming pages.";
    };

    enableSnapshot = mkOption {
      type = types.bool;
      default = false;
      description = "Enable LeafWiki's built-in ZIP snapshots (off by default when ZFS + Restic backups cover dataDir).";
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

    extraEnvironment = mkOption {
      type = types.attrsOf types.str;
      default = {};
      description = "Extra LEAFWIKI_* environment variables merged into the container environment.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.virtualisation.docker.enable || config.virtualisation.podman.enable;
        message = "leafwiki requires a container runtime (set docker.enable = true).";
      }
    ];

    virtualisation.oci-containers.containers.leafwiki = {
      inherit (cfg) image;
      # upstream Dockerfile ships without USER; run unprivileged matching dataDir ownership
      user = "1000:1000";
      ports = ["${cfg.listenAddress}:${toString cfg.port}:8080"];
      volumes = ["${cfg.dataDir}:/app/data"];
      environment =
        {
          TZ = cfg.timezone;
          LEAFWIKI_HOST = "0.0.0.0";
          LEAFWIKI_PORT = "8080";
          LEAFWIKI_DATA_DIR = "/app/data";
          LEAFWIKI_PUBLIC_URL = "${cfg.scheme}://${cfg.domain}";
          LEAFWIKI_ALLOW_INSECURE = lib.boolToString cfg.allowInsecure;
          LEAFWIKI_PUBLIC_ACCESS = lib.boolToString cfg.publicAccess;
          LEAFWIKI_TRUSTED_PROXY_IPS = lib.concatStringsSep "," cfg.trustedProxyIps;
          LEAFWIKI_ENABLE_REVISION = lib.boolToString cfg.enableRevision;
          LEAFWIKI_ENABLE_LINK_REFACTOR = lib.boolToString cfg.enableLinkRefactor;
          LEAFWIKI_SNAPSHOT = lib.boolToString cfg.enableSnapshot;
        }
        // lib.optionalAttrs (cfg.adminUsername != null) {
          LEAFWIKI_ADMIN_USERNAME = cfg.adminUsername;
        }
        // lib.optionalAttrs (cfg.adminEmail != null) {
          LEAFWIKI_ADMIN_EMAIL = cfg.adminEmail;
        }
        // cfg.extraEnvironment;
      environmentFiles = lib.optional (cfg.environmentFile != null) cfg.environmentFile;
      extraOptions = ["--memory=${cfg.memoryLimit}"];
    };

    # the container runs as non-root uid/gid 1000. create and own dataDir in
    # preStart (after RequiresMountsFor mounts the ZFS dataset) rather than
    # systemd-tmpfiles, because on a live nixos-rebuild switch that adds a new
    # dataset, tmpfiles-resetup runs before the new mount unit starts and leaves
    # the mounted dataset root owned by root:root.
    systemd.services.${containerUnit} = {
      unitConfig.RequiresMountsFor = cfg.dataDir;
      preStart = lib.mkBefore ''
        mkdir -p ${lib.escapeShellArg cfg.dataDir}
        chown 1000:1000 ${lib.escapeShellArg cfg.dataDir}
        chmod 0750 ${lib.escapeShellArg cfg.dataDir}
      '';
    };
  };
}
