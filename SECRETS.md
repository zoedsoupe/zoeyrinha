# secrets

Secrets are edited with [sops](https://getsops.io) and decrypted by
[sops-nix](https://github.com/Mic92/sops-nix) during system or Home Manager
activation. Only ciphertext is committed. Plaintext never goes in Nix options
or `home.sessionVariables`.

## keys

The public recipients and host-specific rules live in `.sops.yaml`. The
`personal` key can edit and recover every file; each host can decrypt only its
own files.

Private keys stay out of the repository:

- personal-mac: `~/.config/sops/age/keys.txt`
- yby: `/var/lib/sops-nix/keys.txt`
- eveo: `/var/lib/sops-nix/keys.txt`

Back up the personal private key separately. Losing every recipient's private
key makes the encrypted files unrecoverable.

## create secrets before switching

Enter the development shell and create every file referenced by the host
configuration. Nix validates these paths while evaluating, so they must exist
before `darwin-rebuild` or `nixos-rebuild`.

The development shell sets `SOPS_AGE_KEY_FILE` to the Mac's
`~/.config/sops/age/keys.txt`, overriding sops' default macOS lookup under
`~/Library/Application Support`. To run sops outside the development shell,
export it first:

```sh
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
```

```sh
nix develop

sops secrets/personal-mac/shell.env
sops secrets/yby/ai-memory.env
sops secrets/yby/beszel-agent.env
sops secrets/yby/blog.env
sops secrets/yby/knot.env
sops secrets/yby/spindle-key.pem
sops secrets/yby/leafwiki.env
sops secrets/yby/pocket-id.env
sops secrets/yby/vikunja.env
sops secrets/yby/kitchenowl.env
sops secrets/yby/stirling-pdf.env
sops secrets/yby/matrix-oidc.yaml
sops secrets/yby/varanda.env
sops secrets/yby/oauth2-proxy.env
sops secrets/yby/ocular.env
sops secrets/yby/paintbox.env
sops secrets/yby/pitaco.env
sops secrets/yby/taina.env
sops secrets/yby/tela.env
sops secrets/yby/vaultwarden.env
sops secrets/yby/restic-r2.env
sops secrets/yby/restic-peer.env

sops secrets/eveo/beszel-agent.env
sops secrets/eveo/gatus.env
sops secrets/eveo/restic-r2.env
sops secrets/eveo/restic-peer.env
```

The sops editor discovers the personal age key automatically on the Mac.
Populate each file by copying values from its existing root-owned `/etc` file;
do not paste them into Nix files or commit plaintext.

Encrypt the existing Cloudflare tunnel JSON as one binary secret:

```sh
sops --encrypt \
  --input-type binary --output-type binary \
  /var/lib/cloudflared/credentials.json > secrets/yby/cloudflared.json
```

Run that command where the existing credentials file and a recipient private
key are available. Alternatively, create `secrets/yby/cloudflared.json` with
`sops` and paste the JSON into the editor.

Create the two `restic-rest-server` htpasswd files (binary sops secrets, one
user per peer):

```sh
# yby's rest-server authenticates eveo
htpasswd -nB eveo | sops --encrypt --input-type binary --output-type binary \
  --filename-override secrets/yby/restic-server.htpasswd /dev/stdin \
  > secrets/yby/restic-server.htpasswd

# eveo's rest-server authenticates yby
htpasswd -nB yby | sops --encrypt --input-type binary --output-type binary \
  --filename-override secrets/eveo/restic-server.htpasswd /dev/stdin \
  > secrets/eveo/restic-server.htpasswd
```

## contents

`personal-mac/shell.env` is sourced and exported by new zsh login shells.
`AI_MEMORY_AUTH_TOKEN` is the first useful value. Add only API tokens needed by
interactive CLI tools; avoid a global `GH_TOKEN`/`GITHUB_TOKEN`, which would
override the GitHub CLI's normal authentication for every repository.

The yby files retain the variable names already consumed by their services:

- `ai-memory.env`: `AI_MEMORY_AUTH_TOKEN`, `OPENCODE_API_KEY`, and any existing
  provider-specific variables.
- `beszel-agent.env`: `KEY` and `TOKEN` from the Beszel Hub (`http://metrics.eveo`).
  `KEY` is the per-system agent key; `TOKEN` is required because yby pushes to
  the hub with `HUB_URL=http://metrics.eveo`.
- `blog.env`, `paintbox.env`, `pitaco.env`, `taina.env`: Phoenix
  `SECRET_KEY_BASE`; pitaco also has `TMDB_TOKEN`.
- `tela.env`: its existing application secrets.
- `knot.env`: `KNOT_MASTER_KEY`.
- `spindle-key.pem`: the persistent EC P-256 signing key for
  `did:web:spindle.zeetech.io`, encrypted as a binary SOPS secret.
- `leafwiki.env`: `LEAFWIKI_JWT_SECRET`, `LEAFWIKI_ADMIN_PASSWORD` (first boot
  only, min 8 chars), and optional `LEAFWIKI_TOTP_ENCRYPTION_KEY` (32+ bytes
  for 2FA).
- `pocket-id.env`: `ENCRYPTION_KEY` (base64-encoded random 32-byte key).
- `vikunja.env`: `VIKUNJA_SERVICE_SECRET` and the Pocket ID client's
  `VIKUNJA_AUTH_OPENID_PROVIDERS_POCKETID_CLIENTID` and
  `VIKUNJA_AUTH_OPENID_PROVIDERS_POCKETID_CLIENTSECRET`.
- `kitchenowl.env`: `JWT_SECRET_KEY`, `OIDC_CLIENT_ID`, and
  `OIDC_CLIENT_SECRET` from the KitchenOwl Pocket ID client.
- `stirling-pdf.env`: the initial local administrator credentials and
  `SECURITY_OAUTH2_CLIENTID` / `SECURITY_OAUTH2_CLIENTSECRET` from Pocket ID.
- `matrix-oidc.yaml`: Synapse's complete `oidc_providers` list, including the
  Pocket ID client ID/secret and user mapping. Replace only the two
  `REPLACE_AFTER_POCKET_ID_SETUP` values during initial setup.
- `varanda.env`: `SECRET_KEY_BASE` (random, at least 64 bytes),
  `OIDC_CLIENT_ID`, and `OIDC_CLIENT_SECRET` from Varanda's Pocket ID client.
  The callback is `https://varanda.zeetech.io/auth/callback`. During initial
  installation, keep the credentials as `REPLACE_AFTER_POCKET_ID_SETUP` until
  the client exists.
- `oauth2-proxy.env`: `OAUTH2_PROXY_COOKIE_SECRET` (exactly 16, 24, or 32
  bytes/chars; generate 32 chars with `openssl rand -base64 24`. Base64 of 32
  bytes yields 44 chars and is rejected by oauth2-proxy),
  `OAUTH2_PROXY_CLIENT_ID`, and `OAUTH2_PROXY_CLIENT_SECRET` from the
  oauth2-proxy Pocket ID client. The callback is
  `https://auth.zeetech.io/oauth2/callback`. During initial installation, keep
  the credentials as `REPLACE_AFTER_POCKET_ID_SETUP` until the client exists.
- `ocular.env`: `GENESIS_JWT_SECRET` (random 32+ byte secret) and
  `GENESIS_CREATE_USERS` (comma-separated `user1!:pass1,user2:pass2`; `!` marks
  admin, idempotent on restart, passwords 8-64 chars without `,` or `:`).
- `vaultwarden.env`: `ADMIN_TOKEN`, SMTP credentials, and other sensitive
  settings.
- `restic-r2.env`: `RESTIC_REPOSITORY=s3:https://<account-id>.r2.cloudflarestorage.com/<yby-bucket>`,
  `RESTIC_PASSWORD`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`.
- `restic-peer.env`: `RESTIC_REPOSITORY=rest:http://yby:<peer-pass>@100.64.0.1:8000/yby`,
  `RESTIC_PASSWORD`.
- `restic-server.htpasswd`: bcrypt htpasswd entry for user `eveo` (matching
  `eveo`'s `restic-peer.env` URL).

The eveo files:

- `beszel-agent.env`: `KEY` from the Beszel Hub. eveo's hub connects to its
  agent over loopback, so no `TOKEN` is needed.
- `gatus.env`: `GATUS_SMTP_PASSWORD`.
- `restic-r2.env`: `RESTIC_REPOSITORY=s3:https://<account-id>.r2.cloudflarestorage.com/<eveo-bucket>`,
  `RESTIC_PASSWORD`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`.
- `restic-peer.env`: `RESTIC_REPOSITORY=rest:http://eveo:<peer-pass>@100.64.0.2:8000/eveo`,
  `RESTIC_PASSWORD`.
- `restic-server.htpasswd`: bcrypt htpasswd entry for user `yby` (matching
  `yby`'s `restic-peer.env` URL).

Non-secret settings such as `PORT`, `PHX_HOST`, `DATABASE_PATH`, `DOMAIN`, and
`TZ` stay in `configuration.nix`.

## update and deploy

After changing `.sops.yaml` recipients, re-encrypt access to existing files:

```sh
sops updatekeys secrets/yby/ai-memory.env
sops updatekeys secrets/personal-mac/shell.env
```

Repeat for each affected file. Then build or switch normally. On yby, secrets
are available under `/run/secrets`; on the Mac, Home Manager exposes the shell
file under `~/.config/sops-nix/secrets/shell`.

Secret changes restart their configured yby services. Start a new shell after
changing the Mac shell secrets. Keep the old `/etc` files until the new setup
has been verified, then remove their plaintext copies deliberately.
