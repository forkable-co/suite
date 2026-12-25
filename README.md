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
                   ┌─────▼────┐    ┌─────▼────┐    …enabled apps (grid0, word0, pdf0, …)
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
  --set word0.postgresql.superuserPassword=... --set word0.postgresql.appPassword=... \
  --set pdf0.postgresql.superuserPassword=... --set pdf0.postgresql.appPassword=... \
  --set seed.adminPassword=... \
  --set word0.enabled=false        # e.g. deploy grid0 only
```

No JWKS paste — the apps fetch it from Keycloak (`id0.jwksUrl`, defaulted to the
in-cluster certs endpoint). Set the ingress hosts in `values.yaml`, point
`id0.keycloak.url` + the apps' `jwksUrl`/`issuer` at the in-cluster Keycloak service
(`<release>-keycloakx-http`), the gateway's `oidc.issuer`/`redirectUrl` at the
browser-reachable Keycloak + gateway URLs, and the `apps[].url` at the apps' URLs.

## Status

The whole flow is wired and each piece verified against live Keycloak 26.8.4:
Keycloak (realm + Organizations + Postgres) · **id0** administering it · the first
org + admin **seeded** on install · **OIDC sign-in** through the gateway · the apps
accepting the Keycloak token (org + entitlements from Organization membership) with
the JWKS **fetched by URL**. `helm dependency build` + `template` + `lint` pass for
the whole composition and for subsets (e.g. `word0.enabled=false`).

Not yet done: a full cluster deploy-test, a suite admin UI over id0, and proving the
multi-org / MSP / brokered-external-IdP models (the realm topology supports them).

MPL-2.0.
