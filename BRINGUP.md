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
yby, git.yby, dash.yby, atuin.yby, draw.yby, docs.yby, finance.yby   ->  <yby tailnet ip, 100.64.0.2 default>
status.eveo, dns.eveo, logs.eveo    ->  100.64.0.1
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

rebuild yby, then register in tangled settings (needs eveo caddy up). clone over ssh on 2222:

```sh
git clone ssh://git@knot.zeetech.io:2222/did:plc:<you>/<repo>
# ~/.ssh/config:  Host knot.zeetech.io   ->   Port 2222
```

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

## 10. leafwiki, ezbookkeeping + excalidraw

create the secrets before rebuilding yby (see [SECRETS.md](SECRETS.md)):

```sh
# LEAFWIKI_JWT_SECRET, LEAFWIKI_TOTP_ENCRYPTION_KEY (optional), EBK_SECURITY_SECRET_KEY
openssl rand -hex 32
```

- `secrets/yby/leafwiki.env`: `LEAFWIKI_JWT_SECRET`, `LEAFWIKI_ADMIN_PASSWORD`
  (min 8 chars; only used on first boot to create the `zoedsoupe` admin), and
  optional `LEAFWIKI_TOTP_ENCRYPTION_KEY` (32+ bytes for 2FA).
- `secrets/yby/ezbookkeeping.env`: `EBK_SECURITY_SECRET_KEY`,
  `EBK_MAIL_SMTP_USER`, `EBK_MAIL_SMTP_PASSWD`, `EBK_MAIL_FROM_ADDRESS`
  (Stalwart account on `mail.zeetech.io:465`).

open `http://docs.yby`, `http://finance.yby`, and `http://draw.yby` after
adding the DNS rewrites above.

ezBookkeeping has web registration disabled; create the initial account once
the container is running:

```sh
sudo docker exec ezbookkeeping /ezbookkeeping/ezbookkeeping \
  userdata user-add -n zoedsoupe -m zoey.spessanha@zeetech.io -i Zoey -p '<password>' -c BRL
```

LeafWiki keeps its Markdown tree, assets, and SQLite stores in `/zdata/leafwiki`.
ezBookkeeping keeps its SQLite database and uploads in `/zdata/ezbookkeeping`.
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
