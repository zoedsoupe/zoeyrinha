# observability

two hosts, two views: Beszel for live host/container health, and
Grafana + VictoriaMetrics for historical PromQL and Loki log correlation.

## architecture

| piece | where | what |
|---|---|---|
| Beszel Hub | `eveo:8090` -> `http://metrics.eveo` | live host, container, systemd and SMART UI |
| Beszel Agent | `eveo:127.0.0.1:45876`, `yby` pushes to `http://metrics.eveo` | reports each host to the hub |
| VictoriaMetrics | `eveo:8428`, 30d retention | Prometheus-compatible time-series store |
| Alloy | every host | scrapes local `node_exporter` (`:9100`) + cAdvisor (`:9338`), remote-writes to VictoriaMetrics |
| Grafana | `eveo:3002` -> `http://logs.eveo` | datasources `Loki` (default) + `VictoriaMetrics` |
| Gatus | `eveo:3001` -> `http://status.eveo` | uptime checks for both hosts and the ops stack |

`yby` sends logs to `http://100.64.0.1:3100` and metrics to
`http://100.64.0.1:8428`. `eveo` uses loopback for both. All dashboards are
tailnet-only behind caddy; nothing listens on the public interface.

## grafana basics

Open `http://logs.eveo` and go to **Explore**. The datasource picker switches
between `VictoriaMetrics` (PromQL) and `Loki` (LogQL).

- **Range** queries answer "how did this change over time"; **Instant**
  queries answer "what is the value right now" and are better for single
  numbers and tables.
- Use the time range picker for `Last 1 hour`, `Last 24 hours`, `Last 7 days`,
  or `Last 30 days`. VictoriaMetrics retains 30 days; Loki retention is shorter.
- **Split view** is the usual debugging layout: put a CPU/RAM PromQL query on
  the left and a LogQL query on the right, then set both to the same time range.
  A spike in `container_cpu_usage_seconds_total` on `yby` can be matched against
  `{host="yby"} |~ "(?i)error|oom|timeout"` at that exact timestamp.
- Alloy scrapes every 15s, so use at least a `5m` rate window for smooth charts;
  shorter windows are noisy.

## promql

Our labels are stable: `host="yby"` or `host="eveo"`, `job="node"` for host
metrics, and `job="cadvisor"` for container metrics. Native services use the
cAdvisor `id` label (`/system.slice/<unit>.service`); Docker containers use the
`name` label.

### per-service memory (native systemd)

```promql
topk(15,
  container_memory_working_set_bytes{
    host="yby",
    job="cadvisor",
    id=~"/system.slice/.*\\.service"
  }
)
```

RSS variant:

```promql
topk(15,
  container_memory_rss{
    host="yby",
    job="cadvisor",
    id=~"/system.slice/.*\\.service"
  }
)
```

### per-container memory (Docker)

```promql
topk(15,
  container_memory_working_set_bytes{
    host="yby",
    job="cadvisor",
    name!=""
  }
)
```

### combined top memory consumers

```promql
topk(20,
  container_memory_working_set_bytes{
    host="yby",
    job="cadvisor",
    id=~"/system.slice/.*\\.service"
  }
  or
  container_memory_working_set_bytes{
    host="yby",
    job="cadvisor",
    name!=""
  }
)
```

### per-service CPU

```promql
topk(15,
  rate(container_cpu_usage_seconds_total{
    host="yby",
    job="cadvisor",
    id=~"/system.slice/.*\\.service"
  }[5m]) * 100
)
```

Docker containers:

```promql
topk(15,
  sum by (name) (
    rate(container_cpu_usage_seconds_total{
      host="yby",
      job="cadvisor",
      name!=""
    }[5m])
  ) * 100
)
```

### host RAM breakdown

```promql
(node_memory_MemTotal_bytes{host="yby"}
  - node_memory_MemAvailable_bytes{host="yby"}) / 1024^3
```

```promql
node_memory_MemAvailable_bytes{host="yby"} / 1024^3
```

```promql
node_memory_Cached_bytes{host="yby"} / 1024^3
```

```promql
(node_memory_SwapTotal_bytes{host="yby"}
  - node_memory_SwapFree_bytes{host="yby"}) / 1024^3
```

### ZFS ARC on yby

`yby` caps ARC at 2 GiB with `zfs.zfs_arc_max=2147483648`; watch both the
current size and the cap:

```promql
node_zfs_arc_size{host="yby"} / 1024^3
```

```promql
node_zfs_arc_c_max{host="yby"} / 1024^3
```

```promql
100 * node_zfs_arc_size{host="yby"} / node_zfs_arc_c_max{host="yby"}
```

### host CPU and load

```promql
100 * (1 - avg by (instance) (
  rate(node_cpu_seconds_total{host="yby", mode="idle"}[5m])
))
```

```promql
node_load1{host="yby"}
node_load5{host="yby"}
node_load15{host="yby"}
```

### disk usage and I/O

```promql
100 * (1
  - node_filesystem_avail_bytes{host="yby", mountpoint=~"/|/zdata.*"}
  / node_filesystem_size_bytes{host="yby", mountpoint=~"/|/zdata.*"})
```

```promql
rate(node_disk_read_bytes_total{host="yby"}[5m])
rate(node_disk_written_bytes_total{host="yby"}[5m])
```

### network throughput

```promql
rate(node_network_receive_bytes_total{
  host="yby",
  device!~"lo|tailscale0|docker.*|veth.*"
}[5m])
```

```promql
rate(node_network_transmit_bytes_total{
  host="yby",
  device!~"lo|tailscale0|docker.*|veth.*"
}[5m])
```

Multiply by 8 for bits/s.

### failed units and restart triage

```promql
node_systemd_unit_state{host="yby", state="failed"} == 1
```

```promql
changes(container_start_time_seconds{
  host="yby",
  job="cadvisor",
  id=~"/system.slice/.*\\.service"
}[15m]) > 0
```

For an OOM or a restart loop, pivot to Loki with the unit name and the spike's
time range:

```logql
{host="yby", unit="pitaco.service"} |~ "(?i)oom|out of memory|killed process|restart"
```

## logql

Alloy lifts `unit`, `container`, `host`, and `level` from the journal, so use
those labels instead of raw `_SYSTEMD_UNIT` fields:

```logql
{host="yby"} |~ "(?i)error"
```

```logql
{host="yby", unit="pitaco.service"}
```

```logql
{host="yby", container="vaultwarden"}
```

```logql
{host="eveo", level=~"err|crit|alert|emerg"}
```

```logql
sum by (unit) (
  rate({host="yby", unit=~".+"} |~ "(?i)error" [5m])
)
```

Correlation recipe: in Explore split view, run a CPU or memory PromQL query on
the left, then run `{host="yby", unit="<service>.service"}` on the right and
align the time range. For Docker, swap `unit` for `container`. For a host-wide
event use `{host="yby"} |~ "(?i)oom|out of memory|killed process"`.

## dashboards

Import via **Dashboards -> New -> Import**, enter the ID, and select the
`VictoriaMetrics` datasource:

- **Node Exporter Full** (`1860`) — host CPU, RAM, ZFS/disk, network, and
  systemd. Set the `instance` variable to `yby` or `eveo`.
- **cAdvisor / Docker & Systemd Containers** (`14282`, or `193` for the
  cAdvisor exporter) — Docker container CPU/RAM/network. Most panels filter on
  `name`, so native NixOS services need a custom panel with
  `id=~"/system.slice/.*\\.service"`. That covers `pitaco`, `paintbox`, `tela`,
  `taina`, `quintal`, `ai-memory`, `knot-rs`, `postgresql`, `headscale`, and
  the other systemd units on `yby`.
- **VictoriaMetrics single-node** (`10229`) — optional; useful only if
  VictoriaMetrics is added to its own scrape targets. We do not self-scrape by
  default.

Use Beszel (`http://metrics.eveo`) for day-to-day live per-service RAM/CPU and
SMART health; use Grafana + VictoriaMetrics for 30-day historical PromQL and
log correlation when something happened before you started watching.
