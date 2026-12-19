# every service module is imported on every nixos host; each one is gated
# behind its own `enable` option
{...}: {
  imports = [
    ./adguard.nix
    ./alloy.nix
    ./backup.nix
    ./caddy.nix
    ./cloudflared.nix
    ./docker.nix
    ./ezbookkeeping.nix
    ./forgejo.nix
    ./gatus.nix
    ./glances.nix
    ./grafana.nix
    ./leafwiki.nix
    ./loki.nix
    ./nextcloud.nix
    ./postgresql.nix
  ];
}
