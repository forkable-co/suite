<p align="center">
  <img src="docs/assets/suite-hero.svg" alt="forkable — the self-hostable document & work suite" width="100%">
</p>

<p align="center">
  <strong>One sign-in. One content plane. Your server.</strong><br>
  A self-hostable alternative to Microsoft&nbsp;365 / Google&nbsp;Workspace — built for NGOs and the social sector.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/license-MPL--2.0-2563eb?style=flat-square" alt="MPL-2.0">&nbsp;
  <img src="https://img.shields.io/badge/deploy-self--hosted-16a34a?style=flat-square" alt="self-hosted">&nbsp;
  <img src="https://img.shields.io/badge/multi--tenant-Keycloak%20orgs-4f46e5?style=flat-square" alt="multi-tenant">&nbsp;
  <img src="https://img.shields.io/badge/auth-OIDC%20%2F%20PKCE-0f766e?style=flat-square" alt="OIDC / PKCE">&nbsp;
  <img src="https://img.shields.io/badge/stack-Rust%20%2B%20React-dc2626?style=flat-square" alt="Rust + React">
</p>

---

The **forkable suite** is a family of small, sharp web apps that feel like **one product**. You sign in
once, and your documents, spreadsheets, PDFs, plans and support tickets all live on infrastructure **you**
control — no per-seat SaaS, no data leaving your tenancy, no silos between apps.

This repository (`suite`) is the **umbrella Helm chart** that composes them into a single deployment: choose
the apps you want with a flag, `helm install`, and the identity, the shell and the shared document store come
wired together. *"care0 + word0 only"* is just which flags you set.

## Who it's for

One deployment, several shapes — because tenancy is **Keycloak Organizations** (one realm, many orgs, each
fenced to the database by row-level security) and every org carries its own **product entitlements**:

- **A single organization** — an NGO or team self-hosting for itself. One org, your users, your server;
  optionally federate your existing identity provider (Entra, Okta, Google) so people keep their logins.
- **A network of organizations** — a parent charity with its chapters, or a coalition of NGOs. Many orgs in
  one realm, isolated from each other, under one admin surface.
- **An MSP / hosting provider** — run the suite once and onboard customers as organizations. Each is isolated,
  brings its **own brokered IdP**, and gets exactly the apps you sell it (word0 for one, the whole suite for
  another) via per-org entitlements; a central MSP-admin role spans them all.
- **Forkable-hosted (SaaS-style)** — the same topology with a provider super-admin. A customer that demands
  hard isolation can get its own realm/database instead of a shared org — opt-in, same identity-api.

In every case: multi-tenant to the database, one sign-in, and only the apps you entitle — self-hostable end to
end. See [identity architecture](https://github.com/forkable-co/0-contrib/blob/main/docs/identity-architecture.md)
for the org/federation model.

## Try it

**Kick the tyres on a local [kind](https://kind.sigs.k8s.io) cluster** — the whole suite behind one sign-in,
from one command:

```sh
git clone https://github.com/forkable-co/suite && cd suite
./scripts/kind-local-content-plane.sh     # builds the apps, seeds an org, prints the URL + admin login
```

You'll need `docker`, `kind`, `kubectl`, `helm` and `openssl` on your `PATH`, and the app repos checked out
as sibling folders (the script builds the content-plane apps from source). It generates the dev credentials,
installs the umbrella, entitles a seeded org, and prints how to sign in.

**It comes up bilingual.** The kind profile enables **English + te reo Māori** — sign in, open any app, and use
the language picker in its chrome to switch; translations are served at runtime, not baked into the images.
Add a language (e.g. Samoan) by editing one list, `global.i18n.locales`, and re-running — no image rebuild.

➡️ **Full step-by-step — prerequisites, the one command, signing in, and troubleshooting:
[docs/local-content-plane.md](docs/local-content-plane.md).**

Standing up a real cluster instead? Jump to **[Deploy](#deploy)** below.

## The apps

| App | What it is |
|-----|------------|
| [![word0](https://img.shields.io/badge/word0-word_processor-2563eb?style=for-the-badge)](https://github.com/forkable-co/word0) | A multi-user, multi-tenant web **word processor** — the WordCraft DOCX engine driven server-side. |
| [![grid0](https://img.shields.io/badge/grid0-spreadsheet-16a34a?style=for-the-badge)](https://github.com/forkable-co/grid0) | A multi-user, multi-tenant web **spreadsheet** — the GridCraft XLSX + formula/calc engine, server-side. |
| [![pdf0](https://img.shields.io/badge/pdf0-pdf_workspace-dc2626?style=for-the-badge)](https://github.com/forkable-co/pdf0) | A web **PDF** workspace — view, annotate, redact, fill forms, sign, compare and OCR; the PdfCraft engine. |
| [![file0](https://img.shields.io/badge/file0-content_plane-4f46e5?style=for-the-badge)](https://github.com/forkable-co/file0) | The shared **document store** — folders, version history, renditions and plain-language permissions. Every app's files live here. |
| [![plan0](https://img.shields.io/badge/plan0-planning-b45309?style=for-the-badge)](https://github.com/forkable-co/plan0) | **Planning & delivery** — programmes, epics, sprints and kanban boards for NGO delivery teams. |
| [![type0](https://img.shields.io/badge/type0-helpdesk-0f766e?style=for-the-badge)](https://github.com/forkable-co/type0) | **Helpdesk** — knowledge base, channels and tickets, plus a support widget embedded in every suite app for help and real-time monitoring. |

## The platform

Four pieces turn the apps into a suite. They are deployed by this chart and are on by default.

| Piece | Role |
|-------|------|
| [**gateway**](https://github.com/forkable-co/gateway) | One sign-in and the cross-app **shell**. The browser only talks to the gateway and Keycloak; it runs the OIDC authorization-code flow (PKCE), renders the branded shell, and loads each enabled app in-frame via that app's `/enter?token=…`. The app switcher shows the intersection of the deployment's apps and the org's entitlements. It also serves the **admin UI** (`/admin`), proxying to id0 and updater with the caller's token. |
| [**id0**](https://github.com/forkable-co/id0) | The suite's **identity-api** — a thin, stateless service over Keycloak's admin REST API: orgs, members, and per-org **product entitlements** (stored as an Organization attribute, so they ride the access token the apps already read). Holds no identity data of its own. |
| [**updater**](https://github.com/forkable-co/updater) | The **update service** behind `/admin/updates` — discovers newer signed, compatible charts in the registry and surfaces them to admins, TrueNAS-style (read-only today; applying via helm is a later phase). Stateless. |
| **Keycloak** | The **identity engine** — users, login, Organizations (tenants), IdP brokering — bundled via the `codecentric/keycloakx` subchart with the `forkable` realm imported. |

## How it fits together

<p align="center">
  <img src="docs/assets/architecture.svg" alt="Architecture diagram: the gateway shell fronts the apps with one Keycloak sign-in; word0, grid0 and pdf0 read and write documents in file0, the shared content plane; type0's support widget rides in every app." width="100%">
</p>

- **One identity.** The gateway runs OIDC/PKCE against Keycloak; the access token carries the user's **org +
  its entitlements**, and every app validates it against the realm JWKS. id0 administers the realm (orgs,
  members, entitlements) — there is no app-specific user store and no second password.
- **One content plane.** [file0](https://github.com/forkable-co/file0) is the suite's document service.
  word0, grid0 and pdf0 don't keep their own document silos — they **open and edit a file0 document in
  place**, under a **single-editor lock**, writing versioned renditions back to the one store. (pdf0 keeps no
  document store of its own at all.) One document, one lineage, every app.
- **One shell.** The gateway renders the branded shell and the launcher; type0's support widget rides along in
  every app. Each deployment is one tenancy on infrastructure you run.

## Deploy

Everything comes up from this one chart — identity, shell, the content plane and every app — off a single
base domain.

### Turnkey (recommended)

[`scripts/install.sh`](scripts/install.sh) takes one `--domain` and does the rest: it derives every host,
enables an ingress for the apps **and for Keycloak** (the OIDC issuer has to be browser-reachable), wires the
gateway's issuer/callback and the in-shell app URLs, sets the ingress class and (with a cert-manager
ClusterIssuer) TLS, generates and reuses the secrets, and installs the published umbrella from
`oci://ghcr.io/forkable-co/charts`:

```sh
scripts/install.sh --domain example.org \
  --ingress-class nginx \
  --tls-issuer letsencrypt-prod      # a cert-manager ClusterIssuer; omit for HTTP only
```

This stands up the full suite at `suite.example.org` (shell), `id.example.org` (Keycloak) and
`grid|word|pdf|file|plan|help.example.org` (the apps), entitles the seeded org to every app, and prints the
admin sign-in. Safe to re-run — it never rotates a generated password. `--dry-run` renders without
installing; `--help` lists every flag (including `--i18n-ref`/`--i18n-locales` for enabled languages).

**Prerequisites:** an ingress controller (class `nginx` by default), optionally cert-manager with a
ClusterIssuer, a default StorageClass (each app + Keycloak bring a small bundled Postgres), and DNS pointing
those hosts — a wildcard `*.example.org` is simplest — at the ingress controller's external address.

### By hand

The script is a thin wrapper over `helm`; drive it yourself if you prefer. Two things the old one-liner got
wrong: **every** app is on by default (so each needs a database password — plan0 and type0 included), and
**type0 takes a single `postgresql.password`** where the others take `superuserPassword` + `appPassword`:

```sh
helm dependency build charts/suite

helm install acme charts/suite \
  --set keycloak.adminPassword=... --set keycloak.dbPassword=... \
  --set keycloak.id0AdminSecret=SHARED --set id0.keycloak.adminClientSecret=SHARED \
  --set seed.adminPassword=... \
  --set file0.postgresql.superuserPassword=... --set file0.postgresql.appPassword=... \
  --set word0.postgresql.superuserPassword=... --set word0.postgresql.appPassword=... \
  --set grid0.postgresql.superuserPassword=... --set grid0.postgresql.appPassword=... \
  --set pdf0.postgresql.superuserPassword=...  --set pdf0.postgresql.appPassword=... \
  --set plan0.postgresql.superuserPassword=... --set plan0.postgresql.appPassword=... \
  --set type0.postgresql.password=... \
  -f values-cluster.example.yaml   # hosts, ingress class/TLS and the OIDC URLs
```

Each app is a dependency from `oci://ghcr.io/forkable-co/charts`, toggled by its `.enabled` flag; id0 and the
gateway are always on, and the apps fetch the realm JWKS from Keycloak by URL — no key paste. The browser only
reaches the gateway and Keycloak, so both need a public ingress: the gateway's `oidc.issuer` is the
browser-reachable Keycloak URL and `oidc.redirectUrl` its own callback. See
[`values-cluster.example.yaml`](values-cluster.example.yaml) for the full host/ingress/TLS/OIDC wiring.

For a one-command local cluster (kind), see [`docs/local-content-plane.md`](docs/local-content-plane.md).

### Secrets

Keycloak signs the tokens — there is no suite-managed keypair. Provide:

| value | what |
|-------|------|
| `keycloak.adminPassword` | Keycloak master-admin bootstrap |
| `keycloak.dbPassword` | the bundled Keycloak Postgres |
| `keycloak.id0AdminSecret` **and** `id0.keycloak.adminClientSecret` | the `id0-admin` client secret — **set both to the same value** (one is rendered into the realm, one is what id0 authenticates with) |
| `<app>.postgresql.{superuser,app}Password` | each enabled app's database — **except type0**, which takes a single `type0.postgresql.password` |
| `seed.adminPassword` | the first org admin, seeded on install |

## The repositories

| Repo | Role |
|------|------|
| [`suite`](https://github.com/forkable-co/suite) · *(this repo)* | The umbrella Helm chart — composes everything into one deployment. |
| [`gateway`](https://github.com/forkable-co/gateway) · [`id0`](https://github.com/forkable-co/id0) | One sign-in + shell · the identity-api over Keycloak. |
| [`file0`](https://github.com/forkable-co/file0) | The content plane — the shared document store. |
| [`word0`](https://github.com/forkable-co/word0) · [`grid0`](https://github.com/forkable-co/grid0) · [`pdf0`](https://github.com/forkable-co/pdf0) | The document editors (word processor · spreadsheet · PDF). |
| [`plan0`](https://github.com/forkable-co/plan0) · [`type0`](https://github.com/forkable-co/type0) | Planning · helpdesk. |
| [`kc-theme`](https://github.com/forkable-co/kc-theme) · [`0-ui`](https://github.com/forkable-co/0-ui) | The branded Keycloak login theme · the shared `@forkable-co/ui` design kit. |
| [`0-contrib`](https://github.com/forkable-co/0-contrib) · [`0-libs`](https://github.com/forkable-co/0-libs) | Engineering standards + architecture docs · shared Rust crates (`zero-tenant`, `zero-authz`, `zero-docstore`, …). |

The platform design is written up in 0-contrib:
[identity architecture](https://github.com/forkable-co/0-contrib/blob/main/docs/identity-architecture.md) ·
[content plane & capabilities](https://github.com/forkable-co/0-contrib/blob/main/docs/platform-content-and-capabilities.md) ·
[content-plane phasing](https://github.com/forkable-co/0-contrib/blob/main/docs/content-plane-phasing.md).

## Status

The composition is wired and each piece verified against live Keycloak 26.8.4: Keycloak (realm +
Organizations + Postgres), id0 administering it, the first org + admin seeded on install, OIDC sign-in
through the gateway, and the apps accepting the Keycloak token (org + entitlements from Organization
membership) with the JWKS fetched by URL. The content plane runs end-to-end on a local kind cluster —
documents created in file0, then opened, edited in place and saved back by pdf0/word0/grid0 under the
single-editor lock. `helm dependency build` + `template` + `lint` pass for the whole composition and for
subsets.

The **admin UI** is wired into the gateway shell (`/admin`): org/member/entitlement management over id0,
plus a read-only **Updates** area (`/admin/updates`) over updater that shows when a component or the whole
suite has a newer version. `helm dependency build` + `template` + `lint` pass for the whole composition and
for subsets.

Not yet done: a full production cluster deploy-test, kind-validating the Updates area end-to-end, applying
updates (the helm executor — a later phase), and proving the multi-org / MSP / brokered-external-IdP models
(the realm topology supports them).

## License

[MPL-2.0](LICENSE).
