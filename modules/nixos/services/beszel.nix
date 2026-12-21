# Beszel: live host, container, systemd and SMART monitoring. the hub runs on
# eveo behind caddy at http://metrics.eveo; agents run on every monitored host.
# yby pushes to the hub over the tailnet, eveo connects over loopback.
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.beszel;
  hubCfg = cfg.hub;
  agentCfg = cfg.agent;
in {
  options.beszel = {
    hub = {
      enable = mkEnableOption "Beszel Hub, the web UI and agent registry";

      host = mkOption {
        type = types.str;
        default = "127.0.0.1";
        description = "Address the Beszel Hub listens on. Keep it on loopback behind caddy.";
      };

      port = mkOption {
        type = types.port;
        default = 8090;
        description = "Loopback port the Beszel Hub web UI listens on.";
      };

      environment = mkOption {
        type = types.attrsOf types.str;
        default = {};
        description = "Environment variables passed to the hub service.";
      };

      environmentFile = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Environment file for hub secrets, outside the Nix store.";
      };
    };

    agent = {
      enable = mkEnableOption "Beszel Agent, reporting this host to the hub";

      listen = mkOption {
        type = types.str;
        default = "127.0.0.1:45876";
        description = "Address the agent listens on. The default keeps it off every public interface.";
      };

      hubUrl = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "http://metrics.eveo";
        description = "Hub base URL for outbound WebSocket push. Leave null when the hub connects to the agent.";
      };

      environmentFile = mkOption {
        type = types.path;
        description = "Environment file holding KEY and, when hubUrl is set, TOKEN.";
      };

      extraFilesystems = mkOption {
        type = types.listOf types.str;
        default = [];
        description = "Extra filesystems to report, as a comma-separated EXTRA_FILESYSTEMS value.";
      };

      smartmon = mkOption {
        type = types.bool;
        default = false;
        description = "Enable SMART disk monitoring.";
      };

      skipSystemd = mkOption {
        type = types.bool;
        default = false;
        description = "Disable systemd service monitoring.";
      };

      skipSystemdLogs = mkOption {
        type = types.bool;
        default = true;
        description = "Disable reading the journal. Alloy already ships those logs to Loki.";
      };

      skipGpu = mkOption {
        type = types.bool;
        default = true;
        description = "Disable GPU monitoring.";
      };

      extraEnvironment = mkOption {
        type = types.attrsOf types.str;
        default = {};
        description = "Extra agent environment variables, merged last.";
      };
    };
  };

  config = lib.mkMerge [
    (mkIf hubCfg.enable {
      services.beszel.hub = {
        enable = true;
        inherit (hubCfg) host port environment environmentFile;
      };
    })

    (mkIf agentCfg.enable {
      services.beszel.agent = {
        enable = true;
        inherit (agentCfg) environmentFile;
        smartmon.enable = agentCfg.smartmon;
        environment =
          {
            LISTEN = agentCfg.listen;
            SKIP_SYSTEMD = agentCfg.skipSystemd;
            SKIP_SYSTEMD_LOGS = agentCfg.skipSystemdLogs;
            SKIP_GPU = agentCfg.skipGpu;
          }
          // lib.optionalAttrs (agentCfg.hubUrl != null) {
            HUB_URL = agentCfg.hubUrl;
          }
          // lib.optionalAttrs (agentCfg.extraFilesystems != []) {
            EXTRA_FILESYSTEMS = lib.concatStringsSep "," agentCfg.extraFilesystems;
          }
          // agentCfg.extraEnvironment;
      };
    })
  ];
}
