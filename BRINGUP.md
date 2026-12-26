# bring-up

order: eveo up -> dns -> headscale -> yby -> self-host apps -> ops.

## 1. eveo

```sh
nixos-anywhere --flake .#eveo root@212.38.89.221
sudo nixos-rebuild switch --flake github:zoedsoupe/zoeyrinha#eveo
```

static ip (hypehost runs no dhcp; the nic comes up on the pinned address).

## 2. dns (cloudflare, grey cloud = dns only)

```
hs.zeetech.io     A   212.38.89.221 # headscale
# can add any other public service here, same ip
```

not orange-cloud: caddy issues certs over TLS-ALPN (needs direct `:443`), and cloudflare drops the pds firehose websocket.

## 3. headscale + join

```sh
sudo headscale users create zoey

sudo tailscale up --login-server=https://hs.zeetech.io --accept-dns=false   # eveo (serves its own login)
sudo tailscale up --login-server=https://hs.zeetech.io                      # yby, laptop, phone

sudo headscale nodes register --user zoey --key <nodekey>
```

tailnet names live in adguard (`http://dns.eveo` -> Filters -> DNS rewrites), no rebuild:

```
yby, git.yby, atuin.yby, draw.yby, docs.yby, finance.yby   ->  <yby tailnet ip, 100.64.0.2 default>
status.eveo, dns.eveo, logs.eveo, metrics.eveo             ->  100.64.0.1
```

## 4. yby

```sh
sudo nixos-rebuild switch --flake github:zoedsoupe/zoeyrinha#yby
```

## 5. pesque (pds account)

```sh
sudo install -m600 /dev/null /zdata/pesque/account.env
sudo -e /zdata/pesque/account.env      # ACCOUNT_HANDLE, ACCOUNT_EMAIL, ACCOUNT_PASSWORD
sudo -u pesque pesque account
sudo -u pesque pesque doctor
```

the account's `did:plc:...` is the knot owner. a custom handle on your own domain also needs `_atproto.<handle>` TXT -> DID.

## 6. knot

`knotOwnerDid` (`hosts/yby/configuration.nix`) is the pesque did. generate the master key once and back it up off-host:

```sh
openssl rand -base64 32
```

Put the generated value in `KNOT_MASTER_KEY` inside
`secrets/yby/knot.env` using sops (see [SECRETS.md](SECRETS.md)).

rebuild yby, then register in tangled settings (needs eveo caddy up). clone over ssh on the standard port:

```sh
git clone ssh://git@knot.zeetech.io/did:plc:<you>/<repo>
```

eveo's administrative ssh uses port 2222 instead, leaving port 22 for the
public knot relay. update its `~/.ssh/config` entry before deploying:

```sshconfig
Host eveo
  Port 2222
```

## 6a. spindle

`spindle.zeetech.io` runs closed-admission CI on yby, with one microVM capped
at 2 vCPUs, 2 GiB RAM and 20 GiB disk. its signing key is encrypted in
`secrets/yby/spindle-key.pem`; keep the SOPS recipients recoverable because
changing this key changes the identity other services trust.

generate and encrypt that key once from the development shell:

```sh
openssl ecparam -name prime256v1 -genkey -noout -out /tmp/spindle-key.pem
sops --encrypt --filename-override secrets/yby/spindle-key.pem \
  --input-type binary --output-type binary \
  /tmp/spindle-key.pem > secrets/yby/spindle-key.pem
rm /tmp/spindle-key.pem
```

add a grey-cloud DNS A record for `spindle.zeetech.io` pointing to eveo, then
rebuild yby and eveo and check:

```sh
curl https://spindle.zeetech.io/_health
```

in a repository's **Settings -> Pipelines**, select
`did:web:spindle.zeetech.io`. only the owner can use it initially; admit
another account on yby with `sudo spindle allowlist add <handle-or-did>`.

## 7. taina

```sh
openssl rand -base64 48
```

Put the generated value in `SECRET_KEY_BASE` inside
`secrets/yby/taina.env` using sops.

## 8. forgejo admin

```sh
sudo -u forgejo forgejo admin user create \
  --admin --username zoedsoupe --email zoey.spessanha@zeetech.io
```

## 9. phoenix + tunnel

```sh
cloudflared tunnel login
cloudflared tunnel create yby
cloudflared tunnel route dns yby zoedsoupe.zeetech.io
cloudflared tunnel route dns yby pitaco.zeetech.io
cloudflared tunnel route dns yby paintbox.zeetech.io
```

Populate the Phoenix env files and encrypt
`~/.cloudflared/<uuid>.json` as `secrets/yby/cloudflared.json` using
[SECRETS.md](SECRETS.md) before rebuilding.

## 10. leafwiki, ocular + excalidraw

create the secrets before rebuilding yby (see [SECRETS.md](SECRETS.md)):

```sh
# LEAFWIKI_JWT_SECRET, LEAFWIKI_TOTP_ENCRYPTION_KEY (optional), GENESIS_JWT_SECRET
openssl rand -hex 32
```

- `secrets/yby/leafwiki.env`: `LEAFWIKI_JWT_SECRET`, `LEAFWIKI_ADMIN_PASSWORD`
  (min 8 chars; only used on first boot to create the `zoedsoupe` admin), and
  optional `LEAFWIKI_TOTP_ENCRYPTION_KEY` (32+ bytes for 2FA).
- `secrets/yby/ocular.env`: `GENESIS_JWT_SECRET` and `GENESIS_CREATE_USERS`
  (comma-separated `user1!:pass1,user2:pass2`, e.g. personal admin + `zeetech`;
  `!` marks admin, usernames 3-32 chars `[A-Za-z0-9_]`, passwords 8-64 chars
  without `,` or `:`). existing users are skipped on restart, and an admin can
  also create or update users from the web UI.

open `http://docs.yby`, `http://finance.yby`, and `http://draw.yby` after
adding the DNS rewrites above.

LeafWiki keeps its Markdown tree, assets, and SQLite stores in `/zdata/leafwiki`.
Ocular keeps its BadgerDB store in `/zdata/ocular` (and supports full JSON
export/import under Tools).
Excalidraw keeps drawings in browser storage, so export `.excalidraw` files for
backups; its self-hosted client has no sharing or collaboration backend.

## 11. ops (eveo)

```sh
# gatus email (icloud app-specific password)
sudo install -d -m 750 /etc/gatus
printf 'GATUS_SMTP_PASSWORD=%s\n' '<app-password>' \
  | sudo tee /etc/gatus/gatus.env > /dev/null
sudo chmod 600 /etc/gatus/gatus.env

# grafana: files are created by tmpfiles owned by the grafana user; fill them once
printf '%s\n' "$(openssl rand -base64 18)" | sudo tee /etc/grafana/admin-password > /dev/null
printf '%s\n' "$(openssl rand -hex 32)"    | sudo tee /etc/grafana/secret-key > /dev/null
```

VictoriaMetrics listens on `eveo:8428` with 30d retention, and Grafana
provisions both the Loki and VictoriaMetrics datasources on first start. Alloy
scrapes local `node_exporter` + cAdvisor, so there is no Grafana setup step.

Beszel bootstraps in two passes because the agent keys are generated by the hub
UI:

1. create the initial sops files so Nix evaluation succeeds (`KEY=` can be a
   placeholder until the hub generates the real values), then rebuild eveo:

   ```sh
   sops secrets/eveo/beszel-agent.env
   sops secrets/yby/beszel-agent.env
   sudo nixos-rebuild switch --flake github:zoedsoupe/zoeyrinha#eveo
   ```

2. open `http://metrics.eveo`, create the admin account, then add both systems:
   - `eveo` at `127.0.0.1:45876` -> copy the generated `KEY` into
     `secrets/eveo/beszel-agent.env`.
   - `yby` with the hub URL `http://metrics.eveo` (outbound WebSocket push) ->
     copy `KEY` and `TOKEN` into `secrets/yby/beszel-agent.env`.

3. rebuild both hosts so the agents pick up the keys:

   ```sh
   sudo nixos-rebuild switch --flake github:zoedsoupe/zoeyrinha#eveo
   sudo nixos-rebuild switch --flake github:zoedsoupe/zoeyrinha#yby
   ```

See [OBSERVABILITY.md](OBSERVABILITY.md) for the metrics pipeline, PromQL/LogQL
examples, and dashboards.

## 12. backups & restore

both hosts run daily Restic backups (`modules/nixos/services/backup.nix`) to two targets:

- `peer`: cross-host append-only `restic-rest-server` over the tailnet (`yby -> eveo:/var/lib/restic/yby`, `eveo -> yby:/zdata/backups-eveo/eveo`).
- `r2`: Cloudflare R2 per-host bucket, pruned automatically (`keep-daily 7`, `keep-weekly 4`, `keep-monthly 6`).

important: live SQLite files (`.db`, `-wal`, `-shm`) are excluded from service paths. before each run, `backupPrepareCommand` dumps consistent snapshots with `sqlite3 .backup` into `/var/cache/restic-staging-<target>/<name>.db` (mode `0700` dir, `root:root`, where `<target>` is `peer` or `r2`). restoring a service directory alone will **not** restore its SQLite database.

### verify or trigger a backup

NixOS installs `restic-peer` and `restic-r2` wrappers on each host (run with `sudo` so they can source `/run/secrets/restic-*`):

```sh
# trigger manually and watch logs
sudo systemctl start restic-backups-peer restic-backups-r2
journalctl -u restic-backups-peer -u restic-backups-r2 -n 50

# list snapshots and inspect contents (swap r2 <-> peer as needed)
sudo restic-r2 snapshots
sudo restic-r2 ls latest /zdata/leafwiki /zdata/ocular /var/cache/restic-staging-r2
sudo restic-r2 check --read-data-subset=5%
```

from the Mac (where `SOPS_AGE_KEY_FILE` is already exported) or a recovery machine with `SOPS_AGE_KEY_FILE` pointing to the personal age key:

```sh
nix shell nixpkgs#sops nixpkgs#restic
set -a
source <(sops -d secrets/yby/restic-r2.env)   # or secrets/eveo/restic-r2.env
set +a
restic snapshots
```

### fast local rollback on yby (zfs)

every dataset in `zfsDatasets` gets automatic ZFS snapshots (`com.sun:auto-snapshot=true`). if the disk is healthy and you just want to roll back a single service (`-r` drops snapshots newer than `<snapshot>`):

```sh
zfs list -t snapshot zdata/leafwiki
sudo systemctl stop docker-leafwiki.service
sudo zfs rollback -r zdata/leafwiki@<snapshot>
sudo systemctl start docker-leafwiki.service
```

you can also inspect files read-only under `/zdata/<dataset>/.zfs/snapshot/<snapshot>/` before rolling back. `eveo` uses ext4, so restores there always come from Restic.

### restore a single service from restic

pick `<target>` (`r2` or `peer`) and use the same target name for both the wrapper (`restic-<target>`) and the staging path (`/var/cache/restic-staging-<target>`). replace `latest` with a snapshot ID from `snapshots` if needed.

never `mv` a `/zdata/<service>` directory on `yby` — each one is a ZFS dataset mountpoint. snapshot it first and replace the contents inside it. on `eveo`, copy the current dir aside with `sudo cp -a` before wiping.

example — `ocular` (file-only BadgerDB store, no staged SQLite DB):

```sh
sudo systemctl stop docker-ocular.service
sudo zfs snapshot zdata/ocular@pre-restore

sudo rm -rf /tmp/restore && sudo mkdir -p /tmp/restore
sudo restic-r2 restore latest \
  --target /tmp/restore \
  --include /zdata/ocular

sudo find /zdata/ocular -mindepth 1 -maxdepth 1 ! -name .zfs -exec rm -rf '{}' +
sudo cp -a /tmp/restore/zdata/ocular/. /zdata/ocular/
sudo rm -f /zdata/ocular/LOCK

sudo systemctl start docker-ocular.service
sudo rm -rf /tmp/restore
```

example — `leafwiki` (multiple state DBs; derived/ephemeral DBs `search.db*`, `links.db*`, `tags.db*`, `properties.db*`, `sessions.db*`, `email_tokens.db*` are excluded on purpose and rebuilt on startup):

```sh
sudo systemctl stop docker-leafwiki.service
sudo zfs snapshot zdata/leafwiki@pre-restore

sudo rm -rf /tmp/restore && sudo mkdir -p /tmp/restore
sudo restic-r2 restore latest \
  --target /tmp/restore \
  --include /zdata/leafwiki \
  --include '/var/cache/restic-staging-r2/leafwiki-*.db'

for name in users favorites usersettings api-keys share-links; do
  src="/tmp/restore/var/cache/restic-staging-r2/leafwiki-${name}.db"
  if sudo test -f "$src"; then
    echo "leafwiki-${name}.db: $(sudo sqlite3 "$src" 'PRAGMA integrity_check;')"
  fi
done

sudo find /zdata/leafwiki -mindepth 1 -maxdepth 1 ! -name .zfs -exec rm -rf '{}' +
sudo cp -a /tmp/restore/zdata/leafwiki/. /zdata/leafwiki/
for pair in \
  users:users.db \
  favorites:favorites.db \
  usersettings:usersettings.db \
  api-keys:api_keys.db \
  share-links:share_links.db; do
  src="/tmp/restore/var/cache/restic-staging-r2/leafwiki-${pair%%:*}.db"
  dst="/zdata/leafwiki/${pair#*:}"
  if sudo test -f "$src"; then
    sudo install -o 1000 -g 1000 -m 0640 "$src" "$dst"
    sudo rm -f "${dst}-wal" "${dst}-shm"
  fi
done

sudo systemctl start docker-leafwiki.service
sudo rm -rf /tmp/restore
```

once verified, drop the safety snapshot (`sudo zfs destroy zdata/<service>@pre-restore`); if anything looks wrong, stop the unit and roll back with `sudo zfs rollback zdata/<service>@pre-restore`.

### sqlite staging map

| host | staged file (`/var/cache/restic-staging-<target>/`) | live path | unit | owner |
| --- | --- | --- | --- | --- |
| yby | `pesque.db` | `/zdata/pesque/pesque.db` | `pesque.service` | `pesque:pesque` (`991:989`) |
| yby | `vaultwarden.db` | `/zdata/vaultwarden/db.sqlite3` | `docker-vaultwarden.service` | `root:root` |
| yby | `leafwiki-{users,favorites,usersettings,api-keys,share-links}.db` | `/zdata/leafwiki/{users,favorites,usersettings,api_keys,share_links}.db` | `docker-leafwiki.service` | `1000:1000` |
| yby | `ai-memory.db` | `/zdata/ai-memory/db/memory.sqlite` | `ai-memory.service` | `ai-memory:ai-memory` |
| yby | `tela.db` | `/zdata/tela/tela.db` | `tela.service` | `tela:tela` (`994:994`) |
| yby | `pitaco.db` | `/zdata/pitaco/pitaco.db` | `pitaco.service` | `pitaco:pitaco` |
| yby | `atuin.db` | `/zdata/atuin/config/atuin.db` | `docker-atuin.service` | `1000:1000` |
| yby | `spindle.db` | `/var/lib/spindle/spindle.db` | `spindle.service` | `root:root` |
| eveo | `stalwart.db` | `/var/lib/stalwart/data/stalwart.db` | `docker-stalwart.service` | `2000:2000` |
| eveo | `headscale.db` | `/var/lib/headscale/db.sqlite` | `headscale.service` | `headscale:headscale` |

file-only backed-up services (no staged SQLite DB): `knot-rs.service` (`/zdata/knot`, `knot:knot`) and `docker-ocular.service` (`/zdata/ocular`, `root:root`, BadgerDB) on `yby`, and `adguardhome.service` (`/var/lib/private/AdGuardHome/AdGuardHome.yaml`, `DynamicUser`, mode `0600`) on `eveo`.

### full-host disaster recovery

1. reinstall NixOS on the host (sections 1 or 4).
2. restore `/var/lib/sops-nix/keys.txt` (or generate a new host age key and run `sops updatekeys` from the Mac using the personal age key; see [SECRETS.md](SECRETS.md)).
3. run `nixos-rebuild switch` so datasets, system users, secrets, and `restic-r2`/`restic-peer` wrappers are in place.
4. stop all backed-up units plus `restic-backups-peer.timer` and `restic-backups-r2.timer` so services do not initialize fresh DBs and timers do not snapshot empty directories.
5. restore from `restic-r2` (or `restic-peer` once Tailscale is joined) into `/tmp/restore` (or `/zdata/restore` on `yby` if larger than the root disk), copy each service's directory into place, install every staged `.db` using the table above, and remove the temporary restore directory.
6. start the service units and backup timers, then verify health endpoints (`http://status.eveo`).

### local pruning of append-only peer repos

remote clients cannot prune `peer` targets (`--append-only`). to reclaim space on the receiving host, run `restic` locally as the `restic` user (prompts for the source host's `RESTIC_PASSWORD` from `restic-peer.env`):

```sh
# on eveo (pruning yby's peer repo)
sudo -u restic restic --no-cache -r /var/lib/restic/yby forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 6

# on yby (pruning eveo's peer repo)
sudo -u restic restic --no-cache -r /zdata/backups-eveo/eveo forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 6
```
