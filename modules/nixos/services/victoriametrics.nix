# VictoriaMetrics: the tailnet time-series store. single binary, local storage,
# 30d retention. alloy scrapes node_exporter and cAdvisor and remote-writes
# here; read the metrics in grafana.
#
# state lives under /var/lib/victoriametrics (DynamicUser + StateDirectory).
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.victoriametrics;
in {
  options.victoriametrics = {
    enable = mkEnableOption "VictoriaMetrics, the tailnet time-series metrics store";

    port = mkOption {
      type = types.port;
      default = 8428;
      description = "HTTP port for ingestion (/api/v1/write) and queries.";
    };

    retention = mkOption {
      type = types.str;
      default = "30d";
      description = "How long to keep samples.";
    };

    extraOptions = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["-loggerLevel=WARN"];
      description = "Extra VictoriaMetrics command-line flags.";
    };
  };

  config = mkIf cfg.enable {
    services.victoriametrics = {
      enable = true;
      listenAddress = ":${toString cfg.port}";
      retentionPeriod = cfg.retention;
      inherit (cfg) extraOptions;
    };

    # agents on other tailnet hosts push here; never the public ip
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [cfg.port];
  };
}
