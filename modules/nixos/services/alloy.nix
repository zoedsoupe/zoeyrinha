# Grafana Alloy as the log shipper: one agent per host reading the systemd
# journal and pushing to loki. promtail is gone from nixpkgs; alloy replaces it
# with the same pipeline. when metricsUrl is set it also scrapes node_exporter
# and cAdvisor and remote-writes to VictoriaMetrics.
#
# everything lands in the journal already, so a single journal source covers
# all three sources we care about:
#   - service logs        _SYSTEMD_UNIT=<service>.service
#   - docker containers   the docker daemon's journald log driver (see docker.nix)
#   - caddy access logs   the `log` directive in a caddy site block
# the relabel rules lift those journal fields into loki labels so grafana can
# filter by unit/container/host/level.
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.alloy;
in {
  options.alloy = {
    enable = mkEnableOption "Grafana Alloy, shipping the journal to loki";

    lokiUrl = mkOption {
      type = types.str;
      example = "http://100.64.0.1:3100";
      description = "Base URL of the loki server to push to (no trailing slash).";
    };

    metricsUrl = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "http://100.64.0.1:8428";
      description = "Base URL of the VictoriaMetrics server for Prometheus remote_write (no trailing slash). When set, enables node_exporter + cAdvisor and scrapes them.";
    };

    nodeExporterPort = mkOption {
      type = types.port;
      default = 9100;
      description = "Loopback port node_exporter listens on.";
    };

    cadvisorPort = mkOption {
      type = types.port;
      default = 9338;
      description = "Loopback port cAdvisor listens on. Avoids 8080, which collides with ocular on yby and headscale on eveo.";
    };

    scrapeInterval = mkOption {
      type = types.str;
      default = "15s";
      description = "How often Alloy scrapes node_exporter and cAdvisor.";
    };

    extraConfig = mkOption {
      type = types.lines;
      default = "";
      description = "Extra alloy (river) config appended to config.alloy, e.g. custom sources.";
    };
  };

  config = mkIf cfg.enable {
    services.alloy.enable = true;

    services.prometheus.exporters.node = mkIf (cfg.metricsUrl != null) {
      enable = true;
      listenAddress = "127.0.0.1";
      port = cfg.nodeExporterPort;
      enabledCollectors = ["systemd"];
    };

    services.cadvisor = mkIf (cfg.metricsUrl != null) {
      enable = true;
      listenAddress = "127.0.0.1";
      port = cfg.cadvisorPort;
      extraOptions = [
        "-housekeeping_interval=15s"
        "-docker_only=false"
        "-disable_metrics=percpu,sched,tcp,udp,advtcp,hugetlb,referenced_memory,resctrl,cpuset,process"
      ];
    };

    environment.etc."alloy/config.alloy".text =
      ''
        // lift journal fields into loki labels (the __journal_* ones are dropped
        // before shipping, so they must be relabeled to survive)
        loki.relabel "journal" {
          forward_to = []

          rule {
            source_labels = ["__journal__systemd_unit"]
            target_label  = "unit"
          }

          rule {
            source_labels = ["__journal_container_name"]
            target_label  = "container"
          }

          rule {
            source_labels = ["__journal__hostname"]
            target_label  = "host"
          }

          rule {
            source_labels = ["__journal_priority_keyword"]
            target_label  = "level"
          }
        }

        loki.source.journal "journal" {
          forward_to    = [loki.write.default.receiver]
          relabel_rules = loki.relabel.journal.rules
          labels        = {job = "systemd-journal"}
        }

        loki.write "default" {
          endpoint {
            url = "${cfg.lokiUrl}/loki/api/v1/push"
          }
        }
      ''
      + "\n"
      + lib.optionalString (cfg.metricsUrl != null) ''
        prometheus.scrape "node" {
          targets = [{
            "__address__" = "127.0.0.1:${toString cfg.nodeExporterPort}",
            "host"        = "${config.networking.hostName}",
            "instance"    = "${config.networking.hostName}",
          }]
          job_name        = "node"
          scrape_interval = "${cfg.scrapeInterval}"
          forward_to      = [prometheus.remote_write.default.receiver]
        }

        prometheus.scrape "cadvisor" {
          targets = [{
            "__address__" = "127.0.0.1:${toString cfg.cadvisorPort}",
            "host"        = "${config.networking.hostName}",
            "instance"    = "${config.networking.hostName}",
          }]
          job_name        = "cadvisor"
          scrape_interval = "${cfg.scrapeInterval}"
          forward_to      = [prometheus.remote_write.default.receiver]
        }

        prometheus.remote_write "default" {
          endpoint {
            url = "${cfg.metricsUrl}/api/v1/write"
          }
        }
      ''
      + lib.optionalString (cfg.extraConfig != "") ("\n" + cfg.extraConfig);
  };
}
