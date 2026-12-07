# Declarative 3-2-1 backups using Restic:
#   - Local SQLite online snapshots via `sqlite3 .backup` into a root-only
#     staging directory so WAL-mode databases are never copied mid-write.
#   - Cross-host encrypted backup over the tailnet to a peer's
#     `restic-rest-server` running in `--append-only` mode (ransomware-safe:
#     clients can only append; pruning runs locally on the receiving host).
#   - Off-site encrypted backup to Cloudflare R2 (or any S3-compatible bucket)
#     with per-host bucket isolation and automatic retention pruning.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.backup;

  # build a prepare script that takes a consistent online copy of every
  # configured SQLite database into a per-target stagingDir so concurrent
  # backup targets never clobber each other's dumps. missing files are skipped
  # cleanly so a stopped/uninitialized service does not break the whole run.
  mkPrepareScript = stagingDir: sqliteDbs:
    lib.optionalString (sqliteDbs != {}) ''
      set -euo pipefail
      install -d -m 0700 -o root -g root ${stagingDir}
      rm -f ${stagingDir}/*.db
      ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: dbPath: ''
        if [ -f ${lib.escapeShellArg dbPath} ]; then
          ${pkgs.sqlite}/bin/sqlite3 ${lib.escapeShellArg dbPath} ".timeout 30000" ".backup '${stagingDir}/${name}.db'"
        fi
      '') sqliteDbs)}
    '';

  mkCleanupScript = stagingDir: sqliteDbs:
    lib.optionalString (sqliteDbs != {}) ''
      rm -rf ${stagingDir}
    '';

  # exclude live SQLite files (plus -wal/-shm) since clean dumps are backed up
  # from stagingDir instead.
  sqliteExcludes = lib.concatLists (
    lib.mapAttrsToList (_: dbPath: [
      dbPath
      "${dbPath}-wal"
      "${dbPath}-shm"
    ])
    cfg.sqliteDbs
  );

  effectiveExclude = cfg.exclude ++ sqliteExcludes;

  mkTargetBackup = name: target: let
    stagingDir = "/var/cache/restic-staging-${name}";
  in {
    inherit (target) environmentFile initialize timerConfig pruneOpts checkOpts extraBackupArgs;
    paths =
      cfg.paths
      ++ lib.optional (cfg.sqliteDbs != {}) stagingDir;
    exclude = effectiveExclude;
    backupPrepareCommand =
      if cfg.sqliteDbs != {}
      then mkPrepareScript stagingDir cfg.sqliteDbs
      else null;
    backupCleanupCommand =
      if cfg.sqliteDbs != {}
      then mkCleanupScript stagingDir cfg.sqliteDbs
      else null;
  };

  targetSubmodule = types.submodule {
    options = {
      environmentFile = mkOption {
        type = types.path;
        description = ''
          Env file (typically a sops-nix secret) setting RESTIC_REPOSITORY,
          RESTIC_PASSWORD, and any backend credentials (e.g. AWS_ACCESS_KEY_ID
          and AWS_SECRET_ACCESS_KEY for Cloudflare R2).
        '';
      };

      initialize = mkOption {
        type = types.bool;
        default = true;
        description = "Initialize the repository automatically on first run.";
      };

      timerConfig = mkOption {
        type = types.nullOr (types.attrsOf types.anything);
        default = {
          OnCalendar = "03:00";
          RandomizedDelaySec = "30m";
          Persistent = true;
        };
        description = "systemd.timer schedule for this backup target.";
      };

      pruneOpts = mkOption {
        type = types.listOf types.str;
        default = [];
        description = ''
          Retention options passed to `restic forget --prune`. Leave empty for
          append-only REST server targets (prune locally on the server instead).
        '';
      };

      checkOpts = mkOption {
        type = types.listOf types.str;
        default = [];
        description = "Optional `restic check` flags run after each backup.";
      };

      extraBackupArgs = mkOption {
        type = types.listOf types.str;
        default = ["--one-file-system" "--compression=auto"];
        description = "Extra arguments passed to `restic backup`.";
      };
    };
  };
in {
  options.backup = {
    enable = mkEnableOption "Restic backups (cross-host and/or off-site S3)";

    paths = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Host paths included in every backup target.";
    };

    exclude = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Exclude patterns applied to every backup target.";
    };

    sqliteDbs = mkOption {
      type = types.attrsOf types.str;
      default = {};
      example = {
        pesque = "/zdata/pesque/pesque.db";
        vaultwarden = "/zdata/vaultwarden/db.sqlite3";
      };
      description = ''
        Map of logical name -> live SQLite database path. Each DB is dumped
        with `sqlite3 .backup` into /var/cache/restic-staging before backup,
        and the live DB plus -wal/-shm are excluded automatically.
      '';
    };

    targets = mkOption {
      type = types.attrsOf targetSubmodule;
      default = {};
      description = "Named Restic backup targets (e.g. `peer`, `r2`).";
    };

    server = {
      enable = mkEnableOption "append-only restic-rest-server over the tailnet";

      listenAddress = mkOption {
        type = types.str;
        example = "100.64.0.1:8000";
        description = "Tailnet IP:port for restic-rest-server to listen on.";
      };

      dataDir = mkOption {
        type = types.path;
        default = "/var/lib/restic";
        description = "Directory storing incoming peer repositories.";
      };

      htpasswdFile = mkOption {
        type = types.path;
        description = "htpasswd file (sops-nix binary secret) authenticating peers.";
      };

      privateRepos = mkOption {
        type = types.bool;
        default = true;
        description = "Restrict each user in htpasswd to a subdirectory matching their username.";
      };

      appendOnly = mkOption {
        type = types.bool;
        default = true;
        description = "Prevent remote clients from deleting or modifying existing snapshots.";
      };
    };
  };

  config = mkIf (cfg.enable || cfg.server.enable) {
    environment.systemPackages = [pkgs.restic pkgs.sqlite];

    services.restic.backups = mkIf cfg.enable (lib.mapAttrs mkTargetBackup cfg.targets);

    # wait for tailscale before running backups so peer REST targets are reachable
    systemd.services = lib.mkMerge [
      (mkIf cfg.enable (lib.mapAttrs' (name: _:
        lib.nameValuePair "restic-backups-${name}" {
          after = ["tailscaled.service"];
          wants = ["tailscaled.service"];
        })
      cfg.targets))

      (mkIf cfg.server.enable {
        restic-rest-server = {
          after = ["tailscaled.service"];
          wants = ["tailscaled.service"];
        };
      })
    ];

    services.restic.server = mkIf cfg.server.enable {
      enable = true;
      inherit (cfg.server) listenAddress dataDir appendOnly privateRepos;
      htpasswd-file = cfg.server.htpasswdFile;
    };

    # Ensure dataDir exists with restic ownership (needed when dataDir is a
    # custom ZFS dataset mountpoint rather than /var/lib/restic).
    systemd.tmpfiles.rules = mkIf cfg.server.enable [
      "d ${cfg.server.dataDir} 0750 restic restic - -"
    ];
  };
}
