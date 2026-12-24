# Keycloak — the suite's identity engine

Keycloak is the IdP for the suite (see
[0-contrib `identity-architecture.md`](https://github.com/forkable-co/0-contrib/blob/main/docs/identity-architecture.md)):
users, credentials, the account + admin consoles, **Organizations** (one realm, an
Organization per tenant), and IdP brokering/SCIM. **id0** is the thin identity-api
over Keycloak's admin REST API; it provisions Organizations, users, and per-org
entitlements at runtime — none of that is baked into the realm here.

## Files

- **`realm/forkable-realm.json`** — the realm template: the `forkable` realm with
  Organizations enabled, the `suite` OIDC client, a **`suite-identity`** client scope
  (default on `suite`) whose mappers put the suite's claims in the token — `sub`,
  `email`, `name`, and **`organization`** (the caller's org id + its `entitlements`,
  from Keycloak **Organization membership**) — plus an `aud = 0-suite` mapper on the
  client. Also the `suite-admin` realm role and the **`id0-admin`** service-account
  client id0 authenticates as. No end-user accounts or orgs: those are runtime data
  id0 creates (an Organization per tenant, with an `entitlements` attribute).

  **`id0-admin`** is provisioned ready to use: a confidential service-account client
  whose service account holds `realm-management`'s `realm-admin`, with the
  **`kc-admin-api`** client scope so its token carries the admin-resource audience +
  scope Keycloak 26.x's admin REST API requires (without that scope the API returns
  401 even with full admin roles). On import, `client_credentials` for `id0-admin`
  can call the admin API immediately — no manual role assignment.

  Its `secret` in the template is a **placeholder** (`CHANGEME-id0-admin-secret`).
  The umbrella renders the real secret into the realm ConfigMap and sets id0's
  `keycloak.adminClientSecret` to the same value, so the two stay in step. Never
  deploy the placeholder.
- **`values.yaml`** — baseline `codecentric/keycloakx` Helm values, pinned to
  **Keycloak 26.8.4**, with `--features=organization` and the realm mounted for
  `--import-realm`. The umbrella renders the realm into a ConfigMap and supplies the
  DB + admin secrets. The production reference is the Kotahi keycloakx setup in the
  `infrastructure` repo.

## How the apps attach

grid0/word0 (and the gateway) validate a JWT against a JWKS and read `sub` + the
`organization` claim. Point them at this realm's issuer + JWKS (`/realms/forkable`
and `/realms/forkable/protocol/openid-connect/certs`); the `suite-identity` scope
supplies the claims.

The `organization` claim is the org-membership mapper's output — a map keyed by org
alias: `{ "<alias>": { "id": "<uuid>", "entitlements": ["grid0", ...] } }`. An app
takes the caller's org, uses its `id` as the tenant and its `entitlements` to gate
access. So entitlements are a **per-org Organization attribute** id0 sets once — not
per-user — and org membership is the tenancy. (Verified on Keycloak 26.8.4: a member's
token carries this claim, and grid0 projects tenant = the Organization id.)

## Local run

The import dir must contain **only** realm JSON(s) — Keycloak imports every `.json`
in it as a realm.

```sh
docker run --rm -p 8086:8080 -e KEYCLOAK_ADMIN=admin -e KEYCLOAK_ADMIN_PASSWORD=admin \
  -e KC_HOSTNAME_STRICT=false -v "$PWD/realm:/opt/keycloak/data/import:ro" \
  quay.io/keycloak/keycloak:26.8.4 start-dev --features=organization --import-realm
```
