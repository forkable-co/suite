# suite

The **forkable suite umbrella chart** — deploy a chosen subset of the 0-suite as
**one product**: shared sign-in (id0), the cross-product shell (gateway), and the
apps you enable, all wired together. "care0 + word0 only" is just which flags you
set.

Design: [0-contrib `docs/platform-identity-and-shell.md`](https://github.com/forkable-co/0-contrib/blob/main/docs/platform-identity-and-shell.md).

## What it composes

```
                 ┌──────────── gateway ────────────┐   one sign-in + the shell
 user ─────────▶ │  signs in to id0, fronts the apps │
                 └───────┬──────────────┬────────────┘
                   ┌─────▼────┐    ┌─────▼────┐    …enabled apps (grid0, word0, …)
                   │  grid0   │    │  word0   │    each an id0 client
                   └─────┬────┘    └─────┬────┘
                 ┌───────▼────────────────▼────────┐
                 │  id0 — shared identity + orgs    │
                 └──────────────────────────────────┘
```

Each app is a dependency pulled from `oci://ghcr.io/forkable-co/charts`, toggled by
its `.enabled` flag. id0 and the gateway are always on. A post-install **seeder**
creates the customer's first org + admin user.

## One sign-in = one keypair

Provide a single RSA keypair: id0 **signs** tokens with the private key; every app
**validates** them against the matching JWKS.

```sh
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 > id0.pem
# derive the JWKS (kid "id0-1"): modulus -> base64url(n), e = AQAB
N=$(openssl rsa -in id0.pem -noout -modulus | sed 's/^Modulus=//' | \
    python3 -c 'import sys,base64;print(base64.urlsafe_b64encode(bytes.fromhex(sys.stdin.read().strip())).rstrip(b"=").decode())')
printf '{"keys":[{"kty":"RSA","use":"sig","alg":"RS256","kid":"id0-1","n":"%s","e":"AQAB"}]}' "$N" > id0.jwks.json
```

## Install (choose your subset)

```sh
helm dependency build charts/suite
helm install acme charts/suite \
  --set-file id0.jwt.privateKey=id0.pem \
  --set-file grid0.id0.jwks=id0.jwks.json \
  --set-file word0.id0.jwks=id0.jwks.json \
  --set id0.postgresql.superuserPassword=... --set id0.postgresql.appPassword=... \
  --set grid0.postgresql.superuserPassword=... --set grid0.postgresql.appPassword=... \
  --set word0.postgresql.superuserPassword=... --set word0.postgresql.appPassword=... \
  --set seed.adminPassword=... \
  --set word0.enabled=false        # e.g. deploy grid0 only
```

Set the ingress hosts in `values.yaml` (the gateway's `apps[].url` must be the
apps' browser-reachable URLs), and point `gateway.gateway.id0Url` / `seed.id0Url`
at the in-cluster id0 service (`<release>-id0:8099`).

## Prerequisites

The subchart versions in `Chart.yaml` must be published to ghcr first:
`id0` and `gateway` (released), and `grid0`/`word0` **with the chart's id0 wiring**
(grid0 chart PR #55 / word0 chart PR #129 → a patch release each). Until those land,
pin the app versions to the releases that include the wiring.

MPL-2.0.
