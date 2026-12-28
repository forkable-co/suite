# Running the content plane locally (kind)

This adds the **content-plane pair** — **file0** (the suite document service) and
**pdf0** (a client of it) — to the local kind suite, and wires them into the shell,
so you can store documents in file0, see the apps in the launcher, and run the first
cross-app capability: **pdf0 renders a file0 document and the derived PDF rendition
appears back on the same document**, with no download/upload.

Design: 0-contrib `docs/content-plane-phasing.md` (Phase 1a/1b) and
`platform-content-and-capabilities.md`. The code is in file0 (`feat/id0-identity`)
and pdf0 (`feat/file0-client`).

## Prerequisites

- The umbrella release `acme` already installed on the `kind-suite` cluster
  (Keycloak + id0 + gateway + word0 + grid0), reachable at the node IP's NodePorts.
- `file0` and `pdf0` checked out as sibling repos on the content-plane branches
  (override paths with `FILE0_DIR` / `PDF0_DIR`).
- `docker`, `kind`, `kubectl`, `helm`, `openssl`, `python3` on `PATH`.

## Bring it up

```sh
./scripts/kind-local-content-plane.sh
```

This builds the two images, loads them into kind, installs file0 + pdf0 (each with a
bundled NOSUPERUSER Postgres), pins their NodePorts, entitles the seeded org to
`file0` + `pdf0`, and adds them to the gateway's app launcher. It also wires
`FILE0_URL` onto the umbrella's word0/grid0 **through the chart** (a
`helm upgrade acme --reuse-values`), so they can Open from / Save to the shared
library — this is a chart value now (`charts/suite/values.yaml` sets `FILE0_URL`
for word0/grid0/pdf0), not a manual `kubectl set env`. It prints the URLs at the
end (all on the kind node IP, e.g. `172.28.0.2`):

| what | URL |
|------|-----|
| Shell (gateway) | `http://<node-ip>:32090` |
| file0 library | `http://<node-ip>:32083/app/` |
| pdf0 | `http://<node-ip>:32084/app/` |
| Keycloak | `http://<node-ip>:32080` |

Sign in through the shell as the seeded admin (`admin@acme.test`; password in the
`acme-kc` secret, key `seedAdminPassword`). The launcher lists grid0, word0, file0
and pdf0.

## Prove the cross-app flow

```sh
./scripts/smoke-content-plane.sh
```

It mints a suite token, stores a small PDF in file0, calls pdf0's `doc.render` over
that document, and prints file0's renditions — you'll see the uploaded `original`
plus a derived `pdf` whose provenance is `produced_by: doc.render`,
`derived_from: <the original's id>`. That derived rendition was written by pdf0
**back into file0**; the bytes never round-tripped a browser.

## What's wired (and what isn't yet)

- **file0 is the document service**: it accepts suite (Keycloak) tokens, projects
  `org → tenant_id` with the same uuids as the rest of the suite, serves `/enter`
  for the shell, and exposes the renditions surface other apps read/write.
- **pdf0 is a client of file0** for the render capability, acting with the end
  user's own token (so file0 authorizes it exactly as its own UI does).
- **Not yet**: pdf0 still keeps its own store for PDFs uploaded directly to pdf0;
  retiring that entirely (so *all* pdf0 documents live in file0) needs a settled
  service-to-service auth story and is the remaining Phase-1 step. word0/grid0 are
  on suite identity but not yet on the content plane (their own storage) — a larger,
  per-editor migration (Phase 2).

## Notes

- Images are built locally and loaded into kind (`image.pullPolicy=Never`), so no
  registry is needed. Re-running the script is safe (`helm upgrade --install`).
- NodePorts 32083 (file0) / 32084 (pdf0) sit alongside the existing 32081 (grid0) /
  32082 (word0) / 32090 (gateway) / 32080 (Keycloak).
- Entitlements are updated on the existing org directly via `kcadm` because the
  seeder only sets them when it first creates the org.
