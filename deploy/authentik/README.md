# Authentik as the identity provider for MaSuite

Authentik holds the real user accounts. MaSuite's Keycloak stays in place but
**brokers** every login to Authentik, so none of the MaSuite apps need changes:

```
Docs / Drive / Meet / Projects ──OIDC──▶ Keycloak (realm: masuite) ──OIDC──▶ Authentik
                                          auth.suite.abq.community           id.abq.community
```

- Users are managed in Authentik. Keycloak creates a matching shadow user
  automatically the first time someone logs in.
- Keycloak's **master** realm (its admin console) keeps its own local login.
  That's your way in if Authentik is down.
- Resource cost: about 1.05 GB RAM (server ~685 MB, worker ~300 MB, Postgres ~75 MB).

Placeholders below: `id.abq.community` is Authentik's host, `masuite` is the
Authentik application slug, and `authentik` is the Keycloak identity-provider
alias. If you change any of them, change them everywhere.

## 1. Start Authentik

DNS: `id.abq.community` is already covered by the `*.abq.community` wildcard.

```bash
cd ~/masuite/deploy/authentik
cp .env.example .env
echo "PG_PASS=$(openssl rand -base64 36 | tr -d '\n=+/')" >> .env
echo "AUTHENTIK_SECRET_KEY=$(openssl rand -base64 60 | tr -d '\n=+/')" >> .env
nano .env          # delete the empty PG_PASS= / AUTHENTIK_SECRET_KEY= lines,
                   # set AUTHENTIK_ALLOW_IPS=<your public IP>/32
docker compose up -d
docker compose ps  # wait until server and worker are (healthy), about 1 minute
```

> **Lock it down before the first start.** Until `akadmin` has a password,
> anyone who reaches `/if/flow/initial-setup/` becomes the admin. Bots scan new
> certificates and claim open setup pages within minutes (this happened on the
> first attempt here). `AUTHENTIK_ALLOW_IPS` is required for exactly this reason.
> Find your IP with `dig +short myip.opendns.com @resolver1.opendns.com -4`.

Open **`https://id.abq.community/if/flow/initial-setup/`** (keep the trailing
slash) and set the `akadmin` email and password. On the first start the worker
spends a short while loading default flows, so a 404 there means wait a
minute and reload.

Once `akadmin` is set, open Authentik to everyone. Edit `.env` to
`AUTHENTIK_ALLOW_IPS=0.0.0.0/0`, then run `docker compose up -d`.

Then create your own non-admin user in Authentik (Directory → Users) for everyday
logins. Keep `akadmin` for administration only.

**Give `akadmin` a different email from your everyday user**, e.g.
`you+authentik-admin@…`. Keycloak links each Authentik identity to one Keycloak
user and won't create a second user with the same email. If you test with
`akadmin` first, your everyday account then fails with "user with this email
already exists". To fix it, unlink and re-link the Keycloak user to the right
Authentik ID (Keycloak: Users → user → Identity provider links). The Authentik
ID is the user's `uid`.

## 2. Authentik: create the application for Keycloak

Admin interface → **Applications → Applications → Create with provider**
(the wizard):

| Field | Value |
|-------|-------|
| Application name / slug | `MaSuite` / `masuite` |
| Provider type | OAuth2/OpenID Connect |
| Authorization flow | `default-provider-authorization-implicit-consent` (no consent screen) |
| Client type | Confidential |
| Redirect URIs | Strict: `https://auth.suite.abq.community/realms/masuite/broker/authentik/endpoint` |
| Signing key | `authentik Self-signed Certificate` (**required**, so tokens are RS256) |
| Scopes | keep the defaults: `openid`, `email`, `profile` |

Copy the **Client ID** and **Client Secret** at the end. The discovery URL is:

```
https://id.abq.community/application/o/masuite/.well-known/openid-configuration
```

Check it from the VPS: `curl -s <that URL> | head -c 200` should print JSON.

## 3. Keycloak: add Authentik as an identity provider

`https://auth.suite.abq.community` → log in to the admin console (master
realm). The username is `admin` and the password is `KEYCLOAK_ADMIN_PASSWORD`
from `~/masuite/.env`, which `./masuite setup` printed on its first run. Keycloak
reads it only on first start, so if you have since changed it, use the new one.
Then switch realm to **masuite** (top-left) → **Identity providers → OpenID
Connect v1.0**:

| Field | Value |
|-------|-------|
| Alias | `authentik` (it's part of the redirect URI above, so it must match) |
| Display name | `abq.community` (or anything you like) |
| Discovery endpoint | the discovery URL from step 2 (fills in the endpoints) |
| Client authentication | Client secret sent as post |
| Client ID / Client Secret | from step 2 |

Save, then on the provider's settings page:

- **Trust Email**: On. This marks the email Authentik sends as verified.
- **Sync mode**: Force. This updates name and email from Authentik on every login.

Also turn off the last-name requirement: **Realm settings → User profile →
`lastName` → Required: off**. Authentik's default `profile` scope sends no
separate family name, so otherwise every new user gets Keycloak's "Update
Account Information" form on first login.

Before going further, test it: open `https://docs.suite.abq.community` in a
private window, click the **abq.community** button on the Keycloak login page,
log in at Authentik, and confirm you land in Docs.

## 4. Keycloak: skip its login page entirely

Still in realm **masuite** → **Authentication → browser** flow → on the
**Identity Provider Redirector** step, click the gear (⚙) → alias
`default-authentik`, Default Identity Provider `authentik` → Save.

From now on the apps send users straight to Authentik. If Keycloak won't let you
configure the built-in flow, **Duplicate** it, configure the redirector in the
copy, and bind the copy as the browser flow (⋮ → Bind flow).

This affects only the `masuite` realm. The admin console (master realm) still
uses Keycloak's own login.

## Existing Keycloak users

If you already ran `./masuite user create` for an email that also exists in
Authentik, your first Authentik login will hit Keycloak's "account already
exists" screen and ask you to link the two accounts. Two ways to handle it:

- **The account is empty**, with no documents or files yet: delete the user in
  Keycloak (realm masuite → Users) before your first Authentik login.
  Keycloak creates a fresh linked user automatically.
- **It has content:** go through the link prompt once and confirm with the
  Keycloak password.

From now on, add users in Authentik only. `./masuite user create` is no longer needed.

## Notes

- **Logout:** logging out of an app ends the Keycloak session, but the Authentik
  session stays alive, so the next login is instant. For a full logout,
  configure it in both systems (Authentik provider "Back-channel logout URI"
  plus Keycloak's front-channel logout), or log out at `id.abq.community`.
- **Upgrades:** bump `AUTHENTIK_TAG` in `.env`, read the release notes
  (https://docs.goauthentik.io/releases/), then run `docker compose pull && docker compose up -d`.
  Don't skip major versions.
- **Backups:** Authentik's Postgres is **not** covered by `./masuite backup`.
  Dump it with `docker compose exec -T postgresql pg_dump -U authentik authentik > authentik-$(date +%F).sql`.
- **Email:** password-recovery and enrollment emails need SMTP settings
  (`AUTHENTIK_EMAIL__*` in `compose.yml`). They're not configured here.
- **Outposts:** the worker has no Docker socket, so Authentik can't deploy
  outposts by itself. You don't need them for OIDC. Add the socket back (and
  `user: root`) only if you later use Authentik's proxy or LDAP outposts.
