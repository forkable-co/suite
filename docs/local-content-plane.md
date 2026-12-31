# Running the suite locally (kind)

Brings the whole suite up on a local `kind` cluster — **grid0 + word0 + pdf0 + file0**
behind **id0 + the gateway** — from one committed profile, so you can sign in once
and move documents across apps over the shared **content plane** (file0). file0 is
the document service; the editors Open from and Save back to its shared library, and
pdf0 renders a file0 document with the derived PDF landing back on the same document —
no download/upload.

Design: 0-contrib `docs/content-plane-phasing.md` and
`platform-content-and-capabilities.md`.

## The kind profile

`charts/suite/values-kind.yaml` is a committed **local-only (lofi) profile**: every
app enabled, NodePorts, the kind node-IP URLs, and the content-plane wiring
(`FILE0_URL`, launcher, entitlements). It carries **no credentials** — every
password/secret is left empty and supplied at install time (see below).

> ⚠️ Local kind only — do not base a real install on this file. It assumes the
> `kind-suite` node IP `172.28.0.2`; the script substitutes your actual IP if it
> differs.

Because the passwords are empty, `helm install -f values-kind.yaml` on its own fails
the chart's "required" checks. Use the script, which generates them (and also builds
file0, pdf0, word0, grid0 and the gateway from local source — their content-plane work
is ahead of the last published images):

```sh
./scripts/kind-local-content-plane.sh
```

If you'd rather drive Helm directly, pass each secret yourself, e.g.
`helm install acme charts/suite -f charts/suite/values-kind.yaml --set keycloak.adminPassword=… --set seed.adminPassword=… …`.

## Prerequisites

- `docker`, `kind`, `kubectl`, `helm`, `openssl` on `PATH`.
- **A `kind` cluster named `suite`** (context `kind-suite`):

  ```sh
  kind create cluster --name suite
  ```

  Credentials are generated on first run and reused from the cluster's Secrets
  afterwards, so the DB passwords stay matched to the Postgres volumes — so re-runs are
  safe, but don't point the script at a cluster already seeded with *different* passwords
  (delete and recreate instead). The script detects the cluster's node IP and substitutes
  it for the profile's default (`172.28.0.2`).
- **The app repos checked out as sibling folders** next to `suite/` — `file0`, `pdf0`,
  `word0`, `grid0`, `gateway` (the script builds each `:local` from source; override any
  path with `FILE0_DIR` / `PDF0_DIR` / `WORD0_DIR` / `GRID0_DIR` / `GATEWAY_DIR`). All are
  on `main`.

## Bring it up

```sh
./scripts/kind-local-content-plane.sh
```

It builds file0, pdf0, word0, grid0 and the gateway from local source, loads them into
kind, generates/reuses the
dev credentials, installs/upgrades the umbrella from `values-kind.yaml` (substituting
your node IP if needed), pins the apps' NodePorts (their charts don't expose a fixed
`service.nodePort`), and entitles the seeded org. URLs (on the kind node IP, e.g.
`172.28.0.2`):

| what | URL |
|------|-----|
| Shell (gateway) | `http://<node-ip>:32090` |
| file0 library | `http://<node-ip>:32083/app/` |
| pdf0 | `http://<node-ip>:32084/app/` |
| Keycloak | `http://<node-ip>:32080` |

The script prints the seeded admin's sign-in password at the end (and how to retrieve
every credential later — see below). The launcher lists grid0, word0, file0 and pdf0.

## Capturing the generated credentials

Credentials are generated once and stored only in the cluster's Secrets; the script
echoes the sign-in password and reuses all of them (never rotating) on re-runs. To
read them back at any time (`<ctx>` = `kind-suite`, `<release>` = `acme`):

```sh
# Shell sign-in password (seeded org admin, admin@acme.test)
kubectl --context kind-suite get secret acme-kc -o jsonpath='{.data.seedAdminPassword}' | base64 -d; echo

# Keycloak master admin (user: admin) / bundled KC Postgres / id0-admin client secret
kubectl --context kind-suite get secret acme-kc -o jsonpath='{.data.adminPassword}'  | base64 -d; echo
kubectl --context kind-suite get secret acme-kc -o jsonpath='{.data.dbPassword}'     | base64 -d; echo
kubectl --context kind-suite get secret acme-kc -o jsonpath='{.data.id0AdminSecret}' | base64 -d; echo

# A per-app database's passwords (app ∈ grid0 | word0 | pdf0 | file0)
kubectl --context kind-suite get secret acme-file0 -o jsonpath='{.data.POSTGRES_SUPERUSER_PASSWORD}' | base64 -d; echo
kubectl --context kind-suite get secret acme-file0 -o jsonpath='{.data.POSTGRES_APP_PASSWORD}'       | base64 -d; echo
```

The smoke test reads the admin password from `acme-kc/seedAdminPassword` the same way.

## Switch languages

The kind profile ships **central serving** on, with English + te reo Māori enabled
(`global.i18n.locales: [en, mi]` in `values-kind.yaml`). No catalogs are baked into
the app images: the script builds + loads the **0-i18n catalog image**, and each app
runs it as an init-container that extracts the enabled locales into a volume the app
serves at `/app/i18n/<locale>.json` and the SPA fetches at runtime.

Sign in, open any app, and use the **language picker** in its chrome — the UI
re-renders in te reo Māori; a missing string falls back to English (English is the
key). You can confirm the serving directly:

```sh
curl -s http://<node-ip>:32081/app/i18n/locales.json   # grid0: the offered locales
curl -s http://<node-ip>:32081/app/i18n/mi.json | head  # the te reo Māori catalog
```

**Add or remove a language** — edit the one list and re-run; the picker updates with
**no app image rebuild** (the init-container just extracts a different set):

```sh
# charts/suite/values-kind.yaml
global:
  i18n:
    locales: [en, mi, sm]   # + Samoa

./scripts/kind-local-content-plane.sh
```

A language appears only if the catalog image carries that app's catalog for it;
otherwise the app simply doesn't offer it (no error). The catalog image is pinned by
`global.i18n.ref` (here `local`; a real cluster pins a published `0-i18n` tag).

## Prove the cross-app flow

```sh
./scripts/smoke-content-plane.sh
```

It mints a suite token, stores a small PDF in file0, calls pdf0's `doc.render` over
that document, and prints file0's renditions — you'll see the uploaded `original` plus
a derived `pdf` whose provenance is `produced_by: doc.render`,
`derived_from: <the original's id>`. That derived rendition was written by pdf0 **back
into file0**; the bytes never round-tripped a browser.

## What's wired

- **file0 is the document service**: it accepts suite (Keycloak) tokens, projects
  `org → tenant_id` with the same uuids as the rest of the suite, serves `/enter` for
  the shell, and exposes the renditions surface other apps read/write.
- **grid0 / word0 / pdf0 are clients of file0**, acting with the end user's own token
  (so file0 authorizes them exactly as its own UI does): each lists the shared library
  (Open from suite) and writes edits back as a rendition (Save to suite / pdf0's
  render), via `FILE0_URL` → the in-cluster `acme-file0` Service.
- **Not yet**: pdf0 still keeps its own store for PDFs uploaded directly to it;
  retiring that entirely (so *all* pdf0 documents live in file0) needs a settled
  service-to-service auth story. word0/grid0 import a copy on Open and write a
  rendition back on Save — editing the file0 document in place end-to-end (live
  sessions bound to the file0 doc) is a later step.

## Pre-release prod-fidelity check

The dev loop runs locally-built `:local` images, so it never exercises the images we
actually ship. To check that the **published** images stand up as a suite before a
release, apply `charts/suite/values-kind-published.yaml` as a second layer — it flips
every app back to the image published at the version pinned in `Chart.yaml`:

```
helm upgrade acme charts/suite \
  -f charts/suite/values-kind.yaml \
  -f charts/suite/values-kind-published.yaml --force-conflicts
```

(Supply the same credential `--set`s the script uses, or run it after the script so
the cluster Secrets already exist.) Caveat: a published image can only run against a
DB schema it knows. If local source has added migrations since a release, that app's
published image will crash with `migration N was previously applied but is missing`
against a dev DB already upgraded by `:local` — so a clean check wants **fresh app
databases** (a fresh cluster, or reset volumes), not a long-lived dev cluster. Roll
back by re-applying with `-f values-kind.yaml` alone.

## Notes

- file0, pdf0, word0, grid0 and the gateway are built locally and loaded into kind
  (`image.pullPolicy: Never`); only id0 pulls its published image from ghcr. Drop an
  app's `image` override in `values-kind.yaml` (or use `values-kind-published.yaml`
  above) to use its published image instead.
- NodePorts 32081 (grid0) / 32082 (word0) / 32083 (file0) / 32084 (pdf0) / 32090
  (gateway) / 32080 (Keycloak, set in the profile via `keycloakx.service.httpNodePort`).
- Entitlements come from `seed.entitlements` on a fresh install; the script also
  converges them on the existing org via `kcadm` (the seeder only sets them on create).
