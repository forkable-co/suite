# suite

The **forkable suite umbrella chart** — deploy a chosen subset of the 0-suite as
**one product**: the identity engine (Keycloak) + the identity-api (id0) + the
cross-product shell (gateway) + the apps you enable. "care0 + word0 only" is just
which flags you set.

Design: [0-contrib `docs/identity-architecture.md`](https://github.com/forkable-co/0-contrib/blob/main/docs/identity-architecture.md).

## What it composes

```
                 ┌──────────── gateway ────────────┐   one sign-in + the shell
 user ─────────▶ │  OIDC to Keycloak, fronts the apps│
                 └───────┬──────────────┬────────────┘
                   ┌─────▼────┐    ┌─────▼────┐    …enabled apps (grid0, word0, …)
                   │  grid0   │    │  word0   │    each validates the Keycloak token
                   └──────────┘    └──────────┘
                 ┌──────────────────┐   ┌──────────────────────────────┐
                 │  Keycloak (IdP)  │◀──│  id0 — identity-api + entitle │
                 │  users · orgs    │   │  (admin REST over Keycloak)    │
                 └──────────────────┘   └──────────────────────────────┘
```

- **Keycloak** (via the `codecentric/keycloakx` subchart, image pinned to 26.8.4)
  is the identity engine: users, login, Organizations (tenants), IdP brokering. The
  umbrella imports the `forkable` realm (the `suite` OIDC client + claim mappers +
  the `id0-admin` service-account client) and bundles a small Postgres for it.
- **id0** administers that realm through Keycloak's admin REST API (orgs, members,
  per-org product entitlements). Stateless.
- Each app is a dependency from `oci://ghcr.io/forkable-co/charts`, toggled by its
  `.enabled` flag.

## Secrets

No token-signing keypair any more — Keycloak signs. Provide:

| value | what |
|-------|------|
| `keycloak.adminPassword` | Keycloak master-admin bootstrap |
| `keycloak.dbPassword` | the bundled Keycloak Postgres |
| `keycloak.id0AdminSecret` **and** `id0.keycloak.adminClientSecret` | the `id0-admin` client secret — **set both to the same value** (Helm values can't self-reference; one is rendered into the realm, one is what id0 authenticates with) |
| `<app>.postgresql.{superuser,app}Password` | each enabled app's database |
| `<app>.id0.jwks` | the realm's JWKS JSON (see the caveat below) |

## Install (choose your subset)

```sh
helm dependency build charts/suite
helm install acme charts/suite \
  --set keycloak.adminPassword=... --set keycloak.dbPassword=... \
  --set keycloak.id0AdminSecret=SHARED --set id0.keycloak.adminClientSecret=SHARED \
  --set grid0.postgresql.superuserPassword=... --set grid0.postgresql.appPassword=... \
  --set-file grid0.id0.jwks=realm-jwks.json \
  --set word0.enabled=false        # e.g. deploy grid0 only
```

Set the ingress hosts in `values.yaml`, point `id0.keycloak.url` at the in-cluster
Keycloak service (`<release>-keycloakx-http`), and make the gateway's `apps[].url`
the apps' browser-reachable URLs.

## Status — what's wired, what's next

**Wired + verified** (`helm dependency build` + `template` + `lint`): Keycloak +
its realm + its Postgres, and **id0** pointed at Keycloak. On install, id0 can
administer the realm immediately (the realm provisions `id0-admin` with the
`kc-admin-api` scope + `realm-admin`). *Not yet cluster-deploy-tested.*

**Not yet wired — needs app/gateway code first:**
- **gateway sign-in** — the gateway still uses id0's old password endpoints (gone);
  its real OIDC authorization-code flow against Keycloak is the next slice. Until
  then, treat gateway sign-in as not functional.
- **app token validation** — grid0/word0 take a *static* JWKS (`<app>.id0.jwks`), so
  today you must paste the realm's JWKS (from
  `{keycloak}/realms/forkable/protocol/openid-connect/certs`). Dynamic JWKS fetch
  (no paste; handles key rotation) is the planned app change.
- ~~first-admin seeding~~ — **done**: a post-install Job bootstraps the first org +
  `suite-admin` admin in Keycloak (as the id0-admin service account; idempotent). Set
  `seed.*` (org, admin email, `seed.adminPassword`).

MPL-2.0.
