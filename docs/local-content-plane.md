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
app enabled, NodePorts, the kind node-IP URLs, the content-plane wiring (`FILE0_URL`,
launcher, entitlements), and fixed throwaway dev credentials.

> ⚠️ Local kind only. Those credentials are not secrets — never reuse them, and never
> base a real install on this file. It assumes the `kind-suite` node IP `172.28.0.2`;
> the script substitutes your actual IP if it differs.

So the suite is one command:

```sh
helm install acme charts/suite -f charts/suite/values-kind.yaml
```

file0 and pdf0 aren't published to ghcr as runnable images yet (file0's chart is, but
its code — and pdf0's file0-client — still ship from source), so use the script, which
builds those two locally first.

## Prerequisites

- A fresh-ish `kind-suite` cluster. The profile's fixed dev DB passwords must match
  the Postgres volumes, so don't point it at a cluster seeded with different
  passwords — delete and recreate instead.
- `file0` and `pdf0` checked out as sibling repos (override paths with `FILE0_DIR` /
  `PDF0_DIR`); pdf0 on the branch carrying its file0-client work until it merges.
- `docker`, `kind`, `kubectl`, `helm`, `openssl` on `PATH`.

## Bring it up

```sh
./scripts/kind-local-content-plane.sh
```

It builds file0 + pdf0 from local source, loads them into kind, installs/upgrades the
umbrella from `values-kind.yaml` (substituting your node IP if needed), pins the apps'
NodePorts (their charts don't expose a fixed `service.nodePort`), and entitles the
seeded org. Everything else is in the profile. URLs (on the kind node IP, e.g.
`172.28.0.2`):

| what | URL |
|------|-----|
| Shell (gateway) | `http://<node-ip>:32090` |
| file0 library | `http://<node-ip>:32083/app/` |
| pdf0 | `http://<node-ip>:32084/app/` |
| Keycloak | `http://<node-ip>:32080` |

Sign in through the shell as the seeded admin (`admin@acme.test`; password
`LocalDev-admin-1` — local only). The launcher lists grid0, word0, file0 and pdf0.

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

## Notes

- file0 + pdf0 images are built locally and loaded into kind (`image.pullPolicy:
  Never`); word0/grid0/gateway/id0 pull their published charts' images from ghcr.
- NodePorts 32081 (grid0) / 32082 (word0) / 32083 (file0) / 32084 (pdf0) / 32090
  (gateway) / 32080 (Keycloak, set in the profile via `keycloakx.service.httpNodePort`).
- Entitlements come from `seed.entitlements` on a fresh install; the script also
  converges them on the existing org via `kcadm` (the seeder only sets them on create).
