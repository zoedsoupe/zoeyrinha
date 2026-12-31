# Sharing yby

Public services for the small community on yby. They do not require Tailscale,
and public signups are closed. Varanda at <https://varanda.zeetech.io> is the
discovery home for the community. Pocket ID is the identity provider for
Vikunja, KitchenOwl, Stirling PDF, Matrix/Element, and Varanda, and it protects
Caderno/LeafWiki and Rascunho/Excalidraw through oauth2-proxy. Pesque/PDS has
its own account management and is listed publicly on Varanda without Pocket ID.

| Service | URL | Purpose |
| --- | --- | --- |
| Varanda | <https://varanda.zeetech.io> | Discovery and home for community services |
| Pocket ID | <https://id.zeetech.io> | Accounts, passkeys, invitations, and SSO |
| Vikunja | <https://tasks.zeetech.io> | Projects, tasks, and teams |
| KitchenOwl | <https://recipes.zeetech.io> | Recipes, shopping lists, and households |
| Stirling PDF | <https://pdf.zeetech.io> | PDF tools |
| Element | <https://chat.zeetech.io> | Matrix web client |
| Synapse | <https://matrix.zeetech.io> | Matrix homeserver for Element and mobile clients |
| Caderno (LeafWiki) | <https://docs.zeetech.io> | Community Markdown wiki, behind Pocket ID |
| Rascunho (Excalidraw) | <https://draw.zeetech.io> | Shared whiteboard, behind Pocket ID |
| oauth2-proxy | <https://auth.zeetech.io> | Pocket ID forward-auth for Caderno and Rascunho |
| Pesque (PDS) | <https://pds.zeetech.io> | Public AT Protocol PDS with its own accounts |

## One-time installation

### 1. Publish DNS and deploy

Add the ten public names to the existing Cloudflare tunnel's DNS routes:

```sh
cloudflared tunnel route dns yby id.zeetech.io
cloudflared tunnel route dns yby tasks.zeetech.io
cloudflared tunnel route dns yby recipes.zeetech.io
cloudflared tunnel route dns yby pdf.zeetech.io
cloudflared tunnel route dns yby chat.zeetech.io
cloudflared tunnel route dns yby matrix.zeetech.io
cloudflared tunnel route dns yby varanda.zeetech.io
cloudflared tunnel route dns yby auth.zeetech.io
cloudflared tunnel route dns yby draw.zeetech.io
cloudflared tunnel route dns yby docs.zeetech.io
```

Deploy yby normally. Pocket ID can be initialized immediately. The other six
OIDC configurations intentionally contain placeholders until their clients
are created in the next step.

### 2. Create the Pocket ID administrator

1. Open <https://id.zeetech.io/setup>.
2. Create the initial administrator and register a passkey. Do this promptly;
   the setup flow is only needed while no administrator exists.
3. Add a second passkey for the administrator under account settings, ideally
   on a different device. Losing every administrator passkey can lock you out.

Open signups are not enabled. `ALLOW_USER_SIGNUPS=withToken` means a new user needs
a valid signup token created by an administrator.

### 3. Register the OIDC clients

In Pocket ID, open **Settings -> Administration -> OIDC clients** and create
six confidential clients. Request the `openid`, `profile`, and `email` scopes;
Varanda and oauth2-proxy also request `groups`. Use these exact callback URLs:

| Client | Callback URL(s) |
| --- | --- |
| Vikunja | `https://tasks.zeetech.io/auth/openid/pocketid` |
| KitchenOwl | `https://recipes.zeetech.io/signin/redirect` and `kitchenowl:/signin/redirect` |
| Stirling PDF | `https://pdf.zeetech.io/login/oauth2/code/pocketid` |
| Matrix/Synapse | `https://matrix.zeetech.io/_synapse/client/oidc/callback` |
| Varanda | `https://varanda.zeetech.io/auth/callback` |
| oauth2-proxy | `https://auth.zeetech.io/oauth2/callback` |

KitchenOwl uses `client_secret_post` for token authentication. The other
clients can use Pocket ID's default confidential-client method.

Varanda and oauth2-proxy use the `groups` scope. Any authenticated Pocket ID
user belongs to `community` in Varanda and in forward-auth, so every community
account can reach Caderno and Rascunho. The `admin` group controls only Oficina
in Varanda; it does not change access to the other services.

Copy each generated client ID and secret into the corresponding encrypted
file, replacing both `REPLACE_AFTER_POCKET_ID_SETUP` values:

```sh
nix develop

sops secrets/yby/vikunja.env
sops secrets/yby/kitchenowl.env
sops secrets/yby/stirling-pdf.env
sops secrets/yby/matrix-oidc.yaml
sops secrets/yby/varanda.env
sops secrets/yby/oauth2-proxy.env
```

- Vikunja: `VIKUNJA_AUTH_OPENID_PROVIDERS_POCKETID_CLIENTID` and
  `VIKUNJA_AUTH_OPENID_PROVIDERS_POCKETID_CLIENTSECRET`.
- KitchenOwl: `OIDC_CLIENT_ID` and `OIDC_CLIENT_SECRET`.
- Stirling PDF: `SECURITY_OAUTH2_CLIENTID` and
  `SECURITY_OAUTH2_CLIENTSECRET`.
- Matrix: `client_id` and `client_secret` under `oidc_providers`.
- Varanda: `OIDC_CLIENT_ID` and `OIDC_CLIENT_SECRET`.
- oauth2-proxy: `OAUTH2_PROXY_CLIENT_ID` and `OAUTH2_PROXY_CLIENT_SECRET`.

Deploy yby again. Secret changes restart the affected services. Then test one
OIDC login at each URL before inviting everyone.

The generated `ENCRYPTION_KEY`, JWT secrets, signing keys, and local admin
password are already random and encrypted. Do not replace them with the OIDC
client credentials.

## Inviting people

### Preferred: one signup link per person

1. In Pocket ID, open **Settings -> Administration -> Users**.
2. Choose **Create signup token**.
3. Set a short expiration (normally 24 hours), a usage limit of **1**, and any
   desired default user group.
4. Send the resulting `https://id.zeetech.io/st/...` link through a private
   channel. Do not post it in a group chat or public issue.
5. The recipient opens the link, enters their account details, and registers a
   passkey using their device, password manager, or security key.

After registration, they can visit <https://id.zeetech.io> to manage passkeys
and then use **Sign in with Pocket ID** at any community service. Their local
Vikunja, KitchenOwl, Stirling PDF, and Matrix accounts are created on first
login.

### Alternative: create the user first

An administrator can create a user under **Administration -> Users**, open that
user, and create a **login code** with a short expiration. Send the code or
one-time `/lc/...` link privately. The recipient uses it once and adds a
passkey.

### Optional email invitations

Manual signup and login links work without SMTP. To send login links by email,
configure a dedicated mailbox in Stalwart and enter its settings under Pocket
ID's **Administration -> Application configuration -> Email**:

- host: `mail.zeetech.io`
- port: `587`
- TLS: `starttls`
- sender/username: the dedicated Pocket ID mailbox
- password: that mailbox's password

Do not reuse an administrator's personal mailbox credentials.

## Using each service

### Vikunja

Sign in through Pocket ID at <https://tasks.zeetech.io>. Create a project and
share it directly, or create a team and add the other community accounts.
Pocket ID groups and Vikunja teams are separate; team membership is managed in
Vikunja.

### KitchenOwl

Sign in through Pocket ID at <https://recipes.zeetech.io>. Create a household
and invite the other members from its household settings. For the mobile app,
use custom server URL `https://recipes.zeetech.io`; the OIDC flow opens in the
browser. KitchenOwl's mobile callback is already included above.

### Stirling PDF

Use Pocket ID at <https://pdf.zeetech.io>. A local emergency administrator is
also configured; its username and random initial password are in
`secrets/yby/stirling-pdf.env` (open with `sops`). Keep this fallback private.

Server-side persistent file storage is disabled. Uploaded documents still pass
through yby's memory and temporary storage while being processed, so everyone
should treat yby's administrator as able to access them.

### Element and Matrix

Open <https://chat.zeetech.io> and choose Pocket ID. Element is already pinned
to the community homeserver. For another Matrix client, enter homeserver
`https://matrix.zeetech.io` manually.

User IDs look like `@username:matrix.zeetech.io`. Create private rooms and
invite people by that ID. For encrypted rooms, save the recovery key when the
client offers it; the server administrator cannot recover encrypted message
history without it.

Federation is enabled on the same public listener, so this is not an isolated
chat network. Do not federate rooms that should remain limited to this group.

## Removing access

Disable the person in Pocket ID first. This prevents future OIDC logins but does
not delete their application data or necessarily revoke every existing app
session. Also remove them from Vikunja teams, KitchenOwl households, Matrix
rooms, and Stirling PDF as appropriate. Delete/deactivate the local application
account when their content no longer needs to be retained.

## Backups and restore points

The existing encrypted Restic backups to eveo and R2 include all new service
state:

- Pocket ID, Vikunja, and KitchenOwl SQLite databases are copied online with
  SQLite `.backup` before every Restic run.
- Synapse's PostgreSQL database is dumped nightly at 01:15 to
  `/var/backup/postgresql`; its keys, configuration, and media are under
  `/var/lib/matrix-synapse`.
- Stirling PDF writes its verified SQL export daily to
  `/zdata/stirling-pdf/backup/db`. Restic excludes the live H2 database files.
- All new state directories have ZFS snapshots enabled as well.

Keep the SOPS age recovery key and Matrix encrypted-room recovery keys outside
Restic. Restoring files without those keys can leave identity data or encrypted
messages unusable.
