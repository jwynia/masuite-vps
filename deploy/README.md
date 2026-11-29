# Multi-service VPS deployment

Runs MaSuite as one tenant on a VPS that also hosts other services, so the VPS
isn't dedicated to MaSuite.

```
                    Internet :80 / :443
                            |
                   Traefik  (deploy/edge/)
           ┌────────────────┴─────────────────┐
  *.suite.abq.community               everything else
  TLS passthrough (SNI)               TLS terminated by Traefik,
           |                          routed by Docker labels
   MaSuite's Caddy                           |
   (own certs, unchanged)          your other compose projects
```

Every stack is its own compose project in its own directory. They share only
the external Docker network `edge`. Stopping or updating MaSuite doesn't affect
the other services.

## DNS

| Record                      | Points to |
|-----------------------------|-----------|
| `*.suite.abq.community`     | VPS IP    |
| `whoami.abq.community` etc. | VPS IP (or one `*.abq.community` wildcard) |

## One-time setup

```bash
docker network create edge

# Edge proxy
cd deploy/edge
cp .env.example .env        # set ACME_EMAIL
docker compose up -d
cd ../..

# MaSuite
./masuite setup             # Production mode, domain: suite.abq.community
ln -s deploy/masuite.override.yml docker-compose.override.yml
./masuite start
```

`docker-compose.override.yml` is gitignored. Docker Compose loads it
automatically, so it applies to every `./masuite` command. It removes Caddy's
host 80/443 bindings and attaches Caddy to `edge` under the alias
`masuite-caddy`. It needs Docker Compose 2.24.4 or later.

If you choose a different MaSuite base domain, update the two regexes in
`deploy/edge/dynamic/masuite.yml`.

## Adding a service

Copy `deploy/examples/whoami/` to a new location, attach the container to the
`edge` network, and set the Traefik labels (`Host(...)`, `certresolver=letsencrypt`,
backend port). Then run `docker compose up -d`. Traefik picks it up without a
restart.

Don't use subdomains under `suite.abq.community` for these services. That
namespace is routed to MaSuite.

## Known limitations

- **Client IPs:** with passthrough, MaSuite's Caddy sees Traefik's container IP
  rather than the real client IP. Fixing this needs PROXY protocol on both ends,
  and that means patching `generate_caddyfile` in `cli/setup_wizard.py`.
- **No HTTP/3 for MaSuite:** UDP 443 can't be routed by hostname, so MaSuite
  falls back to HTTP/1.1 and HTTP/2.
- **Docker socket:** Traefik mounts the Docker socket read-only. For extra
  hardening, put a socket proxy (e.g. `tecnativa/docker-socket-proxy`) in front
  of it.
- **Ports not behind the proxy:** `25` (Messages), `7881` and `7882/udp` (LiveKit)
  are still bound directly to the host. Don't reuse them.
