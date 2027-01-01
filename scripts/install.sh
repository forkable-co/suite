#!/usr/bin/env bash
#
# install.sh — turnkey install of the forkable suite onto a real Kubernetes cluster.
#
# One thing to choose: a base domain. Everything else is derived:
#
#   suite.<domain>   the shell (gateway) + OIDC callback
#   id.<domain>      Keycloak (the browser-reachable OIDC issuer)
#   grid|word|pdf|file|plan|help.<domain>   the apps
#
# What it does:
#   * generates the secrets on first run and REUSES them from the cluster's own
#     Secrets on re-runs (so Postgres passwords keep matching their volumes — the
#     script never rotates an existing password), nothing is written to disk;
#   * enables an Ingress for every app AND for Keycloak (the issuer must be
#     browser-reachable), wires the ingress class and, if you pass a cert-manager
#     ClusterIssuer, TLS;
#   * wires the gateway's OIDC issuer/redirect and the in-shell app URLs to the
#     derived hosts, and handles type0's one-off Postgres secret key;
#   * installs the published umbrella from oci://ghcr.io/forkable-co/charts, with
#     every app enabled (full suite), then entitles the seeded org to all of them.
#
# Prerequisites on the target cluster:
#   * an Ingress controller (default class `nginx`; override with --ingress-class);
#   * optional but recommended: cert-manager with a ClusterIssuer (--tls-issuer);
#   * a default StorageClass (each app + Keycloak bring a small bundled Postgres);
#   * DNS: point the eight hostnames above at the ingress controller's external IP
#     (a wildcard *.<domain> is simplest).
#   * helm, kubectl, openssl on PATH.
#
# Local tooling needs: helm, kubectl, openssl. Safe to re-run.
set -euo pipefail

# --- flags ----------------------------------------------------------------------
DOMAIN="" CTX="" RELEASE="acme" CHART_REF="oci://ghcr.io/forkable-co/charts/suite"
CHART_VERSION="" INGRESS_CLASS="nginx" TLS_ISSUER="" BRAND="Forkable" ADMIN_EMAIL="admin@acme.example"
I18N_REF="" I18N_LOCALES="" DRY_RUN=0

usage() {
  cat <<'USAGE'
Usage: install.sh --domain <base-domain> [options]

Required:
  --domain <d>          base domain; hosts become suite.<d>, id.<d>, grid.<d>, …

Options:
  --context <ctx>       kube-context to target (default: current)
  --release <name>      helm release name (default: acme)
  --ingress-class <c>   ingressClassName for every ingress (default: nginx)
  --tls-issuer <name>   cert-manager ClusterIssuer; enables HTTPS on every host
                        (omit → HTTP only, fine for a throwaway test cluster)
  --brand <text>        shell brand/headline (default: Forkable)
  --admin-email <e>     seeded org-admin sign-in email (default: admin@acme.example)
  --i18n-ref <tag>      ghcr.io/forkable-co/0-i18n image tag for central serving
  --i18n-locales <csv>  enabled locales, e.g. en,mi,sm (requires --i18n-ref)
  --chart-ref <ref>     chart to install (default: the published OCI umbrella);
                        pass a local path (e.g. charts/suite) to test a build
  --chart-version <v>   umbrella chart version (OCI only; default: latest)
  --dry-run             render with `helm template` and print; install nothing
  -h, --help            this help
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --domain)        DOMAIN=$2; shift 2;;
    --context)       CTX=$2; shift 2;;
    --release)       RELEASE=$2; shift 2;;
    --ingress-class) INGRESS_CLASS=$2; shift 2;;
    --tls-issuer)    TLS_ISSUER=$2; shift 2;;
    --brand)         BRAND=$2; shift 2;;
    --admin-email)   ADMIN_EMAIL=$2; shift 2;;
    --i18n-ref)      I18N_REF=$2; shift 2;;
    --i18n-locales)  I18N_LOCALES=$2; shift 2;;
    --chart-ref)     CHART_REF=$2; shift 2;;
    --chart-version) CHART_VERSION=$2; shift 2;;
    --dry-run)       DRY_RUN=1; shift;;
    -h|--help)       usage; exit 0;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 1;;
  esac
done
[ -n "$DOMAIN" ] || { echo "ERROR: --domain is required" >&2; usage >&2; exit 1; }
[ -z "$I18N_LOCALES" ] || [ -n "$I18N_REF" ] || {
  echo "ERROR: --i18n-locales needs --i18n-ref (the catalog image to serve them from)" >&2; exit 1; }

HELM=(helm); KUBECTL=(kubectl)
[ -n "$CTX" ] && { HELM+=(--kube-context "$CTX"); KUBECTL+=(--context "$CTX"); }

# --- hosts derived from the one domain ------------------------------------------
SUITE_HOST="suite.$DOMAIN"
ID_HOST="id.$DOMAIN"
# https when TLS is on, else http — the scheme Keycloak mints into token issuers.
SCHEME=$([ -n "$TLS_ISSUER" ] && echo https || echo http)
# app key -> host prefix (the gateway's app keys; type0 is surfaced as "help")
APPS=(grid0 word0 pdf0 file0 plan0 type0)
host_for() { case "$1" in
  grid0) echo "grid.$DOMAIN";; word0) echo "word.$DOMAIN";; pdf0) echo "pdf.$DOMAIN";;
  file0) echo "file.$DOMAIN";; plan0) echo "plan.$DOMAIN";; type0) echo "help.$DOMAIN";;
esac; }

# --- secrets: reuse from the cluster, else generate -----------------------------
sec() { "${KUBECTL[@]}" get secret "$1" -o jsonpath="{.data.$2}" 2>/dev/null | base64 -d || true; }
gen() { openssl rand -hex 16; }
reuse_or_gen() { local v; v=$(sec "$1" "$2"); echo "${v:-${3:-$(gen)}}"; }

KC_ADMIN=$(reuse_or_gen "$RELEASE-kc" adminPassword)
KC_DB=$(reuse_or_gen "$RELEASE-kc" dbPassword)
ID0_SECRET=$(reuse_or_gen "$RELEASE-kc" id0AdminSecret)
SEED_ADMIN=$(reuse_or_gen "$RELEASE-kc" seedAdminPassword "Admin-$(openssl rand -hex 12)")

secrets=(
  --set "keycloak.adminPassword=$KC_ADMIN"
  --set "keycloak.dbPassword=$KC_DB"
  --set "keycloak.id0AdminSecret=$ID0_SECRET"
  --set "id0.keycloak.adminClientSecret=$ID0_SECRET"
  --set "seed.adminPassword=$SEED_ADMIN"
  --set "seed.adminEmail=$ADMIN_EMAIL"
)
# file0/word0/grid0/pdf0/plan0 take a superuser + app password; type0 takes one.
for app in grid0 word0 pdf0 file0 plan0; do
  su=$(reuse_or_gen "$RELEASE-$app" POSTGRES_SUPERUSER_PASSWORD)
  ap=$(reuse_or_gen "$RELEASE-$app" POSTGRES_APP_PASSWORD)
  secrets+=( --set "$app.postgresql.superuserPassword=$su" --set "$app.postgresql.appPassword=$ap" )
done
T0=$(reuse_or_gen "$RELEASE-type0" POSTGRES_PASSWORD)
secrets+=( --set "type0.postgresql.password=$T0" )

# --- generate the host/ingress/TLS/i18n values ----------------------------------
# non-secret wiring goes in a values file (readable, re-usable); secrets go via
# --set so they never touch disk.
VALUES_OUT=$(mktemp "${TMPDIR:-/tmp}/suite-values.XXXXXX.yaml")
trap 'rm -f "$VALUES_OUT"' EXIT

tls_anno() { [ -n "$TLS_ISSUER" ] || return 0; printf '      cert-manager.io/cluster-issuer: %s\n' "$TLS_ISSUER"; }
tls_block() { # <indent-spaces> <host> <secretName>
  [ -n "$TLS_ISSUER" ] || return 0
  local i=$1 h=$2 s=$3
  printf '%stls:\n%s  - hosts: [%s]\n%s    secretName: %s\n' "$i" "$i" "$h" "$i" "$s"
}

{
  # global i18n (central serving) — only when a catalog image tag is given
  if [ -n "$I18N_REF" ]; then
    echo "global:"
    echo "  i18n:"
    echo "    ref: \"$I18N_REF\""
    if [ -n "$I18N_LOCALES" ]; then
      printf '    locales: [%s]\n' "$(echo "$I18N_LOCALES" | sed 's/,/, /g')"
    fi
  fi

  # Keycloak — the OIDC issuer must be browser-reachable
  echo "keycloakx:"
  echo "  ingress:"
  echo "    enabled: true"
  echo "    ingressClassName: $INGRESS_CLASS"
  echo "    annotations:"
  tls_anno
  echo "    rules:"
  echo "      - host: $ID_HOST"
  echo "        paths:"
  echo "          - path: /"
  echo "            pathType: Prefix"
  tls_block "    " "$ID_HOST" "${RELEASE}-kc-tls"

  # id0 validates caller tokens against the PUBLIC issuer (browser tokens carry it),
  # while still reaching Keycloak in-cluster for admin calls + JWKS.
  echo "id0:"
  echo "  keycloak:"
  echo "    issuer: \"$SCHEME://$ID_HOST/realms/forkable\""

  # gateway — shell host, OIDC wiring, and the in-shell app URLs
  echo "gateway:"
  echo "  gateway:"
  echo "    brand: \"$BRAND\""
  echo "    oidc:"
  echo "      issuer: \"$SCHEME://$ID_HOST/realms/forkable\""
  echo "      redirectUrl: \"$SCHEME://$SUITE_HOST/auth/callback\""
  echo "    apps:"
  for app in "${APPS[@]}"; do
    echo "      - key: $app"
    echo "        name: $app"
    echo "        url: \"$SCHEME://$(host_for "$app")\""
  done
  echo "  ingress:"
  echo "    enabled: true"
  echo "    className: $INGRESS_CLASS"
  echo "    annotations:"
  tls_anno
  echo "    hosts:"
  echo "      - host: $SUITE_HOST"
  echo "        paths:"
  echo "          - path: /"
  echo "            pathType: Prefix"
  tls_block "    " "$SUITE_HOST" "${RELEASE}-suite-tls"

  # each app — its own ingress host
  for app in "${APPS[@]}"; do
    h=$(host_for "$app")
    echo "$app:"
    # every app must validate tokens whose issuer is the PUBLIC Keycloak URL (what the
    # browser gets through the gateway), not the in-cluster default it ships with.
    echo "  id0:"
    echo "    issuer: \"$SCHEME://$ID_HOST/realms/forkable\""
    # plan0 denies framing by default; let the suite shell embed it in its app iframe.
    if [ "$app" = plan0 ]; then
      echo "  frameAncestors: \"'self' $SCHEME://$SUITE_HOST\""
    fi
    echo "  ingress:"
    echo "    enabled: true"
    echo "    className: $INGRESS_CLASS"
    echo "    annotations:"
    tls_anno
    echo "    hosts:"
    echo "      - host: $h"
    echo "        paths:"
    echo "          - path: /"
    echo "            pathType: Prefix"
    tls_block "    " "$h" "${RELEASE}-${app}-tls"
  done
} > "$VALUES_OUT"

[ -n "$TLS_ISSUER" ] || echo ">> NOTE: no --tls-issuer given — ingresses are HTTP only (ok for a test cluster)."

# --- resolve the chart ----------------------------------------------------------
chart_args=("$CHART_REF")
if [ -d "$CHART_REF" ]; then
  echo ">> building chart dependencies for local chart $CHART_REF"
  "${HELM[@]}" dependency build "$CHART_REF" >/dev/null
elif [ -n "$CHART_VERSION" ]; then
  chart_args+=(--version "$CHART_VERSION")
fi

# --- install / upgrade ----------------------------------------------------------
echo ">> $RELEASE from $CHART_REF (domain $DOMAIN, ingress-class $INGRESS_CLASS${TLS_ISSUER:+, TLS via $TLS_ISSUER})"
if [ "$DRY_RUN" = 1 ]; then
  "${HELM[@]}" template "$RELEASE" "${chart_args[@]}" -f "$VALUES_OUT" "${secrets[@]}"
  echo ">> dry-run only; nothing installed." >&2
  exit 0
fi
"${HELM[@]}" upgrade --install "$RELEASE" "${chart_args[@]}" -f "$VALUES_OUT" "${secrets[@]}" --timeout 10m

# --- entitle the seeded org to every app ----------------------------------------
# The seeder sets entitlements when it CREATES the org; on a re-run converge them
# directly (as the id0-admin service account) so all apps show in the launcher.
echo ">> entitling the seeded org to every app"
"${KUBECTL[@]}" exec "$RELEASE-keycloakx-0" -- bash -c '
  set -e
  K=/opt/keycloak/bin/kcadm.sh
  $K config credentials --server http://localhost:8080 --realm forkable \
     --client id0-admin --secret '"$ID0_SECRET"' >/dev/null
  ORGID=$($K get organizations -r forkable --fields id,name --format csv --noquotes 2>/dev/null \
     | grep -i "Acme" | head -1 | cut -d, -f1)
  $K update organizations/$ORGID -r forkable \
     -s '"'"'attributes.entitlements=["grid0","word0","file0","pdf0","plan0","type0"]'"'"'
  echo "entitlements updated for org $ORGID"
' || echo ">> (entitlement convergence skipped — Keycloak not ready yet; the seeder sets them on first install)"

cat <<EOF

Suite is installing. Point DNS for these hosts at your ingress controller:

  Shell:     https://$SUITE_HOST
  Keycloak:  https://$ID_HOST
  Apps:      https://grid.$DOMAIN  https://word.$DOMAIN  https://pdf.$DOMAIN
             https://file.$DOMAIN  https://plan.$DOMAIN  https://help.$DOMAIN

Sign in as the seeded org admin:

  email:     $ADMIN_EMAIL
  password:  $SEED_ADMIN

Retrieve generated credentials later (they live only in cluster Secrets):

  kubectl ${CTX:+--context $CTX} get secret $RELEASE-kc -o jsonpath='{.data.seedAdminPassword}' | base64 -d; echo

Re-running this script reuses every generated password (it never rotates one).
EOF
