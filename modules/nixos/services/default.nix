# every service module is imported on every nixos host; each one is gated
# behind its own `enable` option
{...}: {
  imports = [
    ./adguard.nix
    ./alloy.nix
    ./backup.nix
    ./beszel.nix
    ./caddy.nix
    ./cloudflared.nix
    ./docker.nix
    ./forgejo.nix
    ./gatus.nix
    ./grafana.nix
    ./leafwiki.nix
    ./loki.nix
    ./nextcloud.nix
    ./ocular.nix
    ./postgresql.nix
    ./victoriametrics.nix
  ];
}
