#!/usr/bin/env bash
#
# kind-local-content-plane.sh — bring the whole suite up on a local kind cluster
# (grid0 + word0 + pdf0 + file0 behind id0 + the gateway), from the committed lofi
# profile charts/suite/values-kind.yaml.
#
# It builds the two apps that aren't published yet (file0 + pdf0) from local source,
# loads them into kind, generates (or reuses) the dev credentials, installs/upgrades
# the umbrella with the kind profile, pins the apps' NodePorts (their charts don't
# expose a fixed nodePort), and entitles the seeded org. The structural config — the
# enabled set, FILE0_URL, the launcher — lives in values-kind.yaml; the credentials
# are NOT committed, they're generated here and kept only in the cluster's Secrets
# (the script prints them + how to retrieve them at the end).
#
# Prerequisites:
#   * An empty-ish `kind-suite` cluster. Credentials are generated on first run and
#     reused from the cluster's Secrets on re-runs, so the DB passwords stay matched
#     to the Postgres volumes — but don't point this at a cluster already seeded with
#     DIFFERENT passwords (delete and recreate instead).
#   * file0 and pdf0 checked out as sibling repos (override with FILE0_DIR/PDF0_DIR);
#     pdf0 on the branch carrying its file0-client work until it merges.
#   * 0-i18n checked out as a sibling repo for the catalog image (central serving;
#     override with I18N0_DIR). Absent → the suite comes up English-only.
#   * docker, kind, kubectl, helm, openssl on PATH.
#
# Safe to re-run: credentials are reused (never rotated) and the rest converges.
set -euo pipefail

CTX=${CTX:-kind-suite}
KIND_CLUSTER=${KIND_CLUSTER:-suite}
RELEASE=${RELEASE:-acme}
FILE0_DIR=${FILE0_DIR:-"$(cd "$(dirname "$0")/../../file0" && pwd)"}
PDF0_DIR=${PDF0_DIR:-"$(cd "$(dirname "$0")/../../pdf0" && pwd)"}
WORD0_DIR=${WORD0_DIR:-"$(cd "$(dirname "$0")/../../word0" && pwd)"}
GRID0_DIR=${GRID0_DIR:-"$(cd "$(dirname "$0")/../../grid0" && pwd)"}
GATEWAY_DIR=${GATEWAY_DIR:-"$(cd "$(dirname "$0")/../../gateway" && pwd)"}
# The 0-i18n catalog image (central serving): the init-container every app runs to
# fill its /app/i18n volume with the enabled locales. Built from the sibling 0-i18n
# checkout here; a real cluster pulls the published ghcr.io/forkable-co/0-i18n tag.
I18N0_DIR=${I18N0_DIR:-"$(cd "$(dirname "$0")/../../0-i18n" && pwd 2>/dev/null)"}
SUITE_CHART=${SUITE_CHART:-"$(cd "$(dirname "$0")/../charts/suite" && pwd)"}
VALUES=${VALUES:-"$SUITE_CHART/values-kind.yaml"}
# The node IP the committed profile assumes; detected below and substituted if it
# differs on this machine.
PROFILE_IP=172.28.0.2
GRID0_NODEPORT=${GRID0_NODEPORT:-32081}
WORD0_NODEPORT=${WORD0_NODEPORT:-32082}
FILE0_NODEPORT=${FILE0_NODEPORT:-32083}
PDF0_NODEPORT=${PDF0_NODEPORT:-32084}
GATEWAY_NODEPORT=${GATEWAY_NODEPORT:-32090}

NODE_IP=$(kubectl --context "$CTX" get nodes \
  -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
echo ">> node IP $NODE_IP"

# --- 1. Build the apps from local source and load them into kind ----------------
# All four app images are built locally: their content-plane work (file0 client,
# edit-in-place, cross-app deep-links) is merged on each app's main but ahead of the
# last published chart/image, so the ghcr images would be stale. Override the source
# dirs with *_DIR, or drop an app from values-kind.yaml's image overrides to use its
# published image instead.
echo ">> building images (file0, pdf0, word0, grid0, gateway)"
( cd "$FILE0_DIR"   && docker build -t file0:local   . )
( cd "$PDF0_DIR"    && docker build -t pdf0:local    . )
( cd "$WORD0_DIR"   && docker build -t word0:local   . )
( cd "$GRID0_DIR"   && docker build -t grid0:local   . )
( cd "$GATEWAY_DIR" && docker build -t gateway:local . )
kind load docker-image file0:local pdf0:local word0:local grid0:local gateway:local --name "$KIND_CLUSTER"

# Central serving: build + load the 0-i18n catalog image the apps' init-containers
# run to fill their /app/i18n volumes (values-kind.yaml sets global.i18n.ref=local +
# locales=[en, mi]). Skipped with a warning if the sibling 0-i18n checkout has no
# catalog Dockerfile — the suite still comes up, English-only.
if [ -n "$I18N0_DIR" ] && [ -f "$I18N0_DIR/Dockerfile" ]; then
  echo ">> building 0-i18n catalog image (central serving)"
  ( cd "$I18N0_DIR" && docker build -t 0-i18n:local . )
  docker tag 0-i18n:local ghcr.io/forkable-co/0-i18n:local
  kind load docker-image ghcr.io/forkable-co/0-i18n:local --name "$KIND_CLUSTER"
else
  echo ">> WARNING: no 0-i18n catalog image (set I18N0_DIR to a 0-i18n checkout with the catalog Dockerfile)."
  echo ">>          The suite will come up English-only; language switching needs central serving."
fi

# --- 2. Resolve credentials -----------------------------------------------------
# values-kind.yaml ships no passwords; generate them on first run and reuse them
# from the cluster's own Secrets afterwards, so re-runs stay stable (the DB passwords
# must keep matching the already-initialised Postgres volumes). Stored only in the
# cluster — see the capture instructions printed at the end.
sec() { kubectl --context "$CTX" get secret "$1" -o jsonpath="{.data.$2}" 2>/dev/null | base64 -d; }
reuse_or_gen() { # <secret> <key> [default-if-absent]
  local v; v=$(sec "$1" "$2" || true)
  echo "${v:-${3:-$(openssl rand -hex 16)}}"
}

KC_ADMIN=$(reuse_or_gen "$RELEASE-kc" adminPassword)
KC_DB=$(reuse_or_gen "$RELEASE-kc" dbPassword)
ID0_SECRET=$(reuse_or_gen "$RELEASE-kc" id0AdminSecret)
# The seeded admin's sign-in password; mixed-case + digits to satisfy any policy.
SEED_ADMIN=$(reuse_or_gen "$RELEASE-kc" seedAdminPassword "Dev-$(openssl rand -hex 12)")

creds=(
  --set "keycloak.adminPassword=$KC_ADMIN"
  --set "keycloak.dbPassword=$KC_DB"
  --set "keycloak.id0AdminSecret=$ID0_SECRET"
  --set "id0.keycloak.adminClientSecret=$ID0_SECRET"
  --set "seed.adminPassword=$SEED_ADMIN"
)
for app in grid0 word0 pdf0 file0; do
  su=$(reuse_or_gen "$RELEASE-$app" POSTGRES_SUPERUSER_PASSWORD)
  ap=$(reuse_or_gen "$RELEASE-$app" POSTGRES_APP_PASSWORD)
  creds+=( --set "$app.postgresql.superuserPassword=$su" --set "$app.postgresql.appPassword=$ap" )
done

# --- 3. Install/upgrade the umbrella from the kind profile ----------------------
# If this machine's kind node IP isn't the one baked into the profile, render a copy
# with the real IP substituted (the profile's URLs are all node-IP:NodePort).
values_file="$VALUES"
if [ "$NODE_IP" != "$PROFILE_IP" ]; then
  values_file=$(mktemp "${TMPDIR:-/tmp}/values-kind.XXXXXX.yaml")
  sed "s/$PROFILE_IP/$NODE_IP/g" "$VALUES" > "$values_file"
  echo ">> substituted node IP $PROFILE_IP -> $NODE_IP into $values_file"
fi
helm --kube-context "$CTX" dependency build "$SUITE_CHART" >/dev/null
# --timeout 10m: on a fresh cluster Keycloak cold-starts (realm import) while the apps
# crash-loop until it's ready, so the post-install seed hook can take several minutes.
helm --kube-context "$CTX" upgrade --install "$RELEASE" "$SUITE_CHART" -f "$values_file" "${creds[@]}" --timeout 10m

# --- 4. Pin stable NodePorts so the shell URLs don't move -----------------------
# The app/gateway charts don't expose a fixed service.nodePort, so pin them here
# (Keycloak's is set in the profile via keycloakx.service.httpNodePort).
pin() { # <service> <port> <nodeport>
  kubectl --context "$CTX" patch svc "$1" -p \
    "{\"spec\":{\"ports\":[{\"name\":\"http\",\"port\":$2,\"targetPort\":\"http\",\"nodePort\":$3}]}}"
}
pin "$RELEASE-gateway" 8099 "$GATEWAY_NODEPORT"
pin "$RELEASE-grid0"   8099 "$GRID0_NODEPORT"
pin "$RELEASE-word0"   8099 "$WORD0_NODEPORT"
pin "$RELEASE-file0"   8100 "$FILE0_NODEPORT"
pin "$RELEASE-pdf0"    8099 "$PDF0_NODEPORT"

# --- 5. Entitle the seeded org to every app ------------------------------------
# The seeder sets entitlements only when it CREATES the org; on a re-run (org already
# present) converge the attribute directly via kcadm (as the id0-admin service acct).
SEC=$(kubectl --context "$CTX" get secret "$RELEASE-kc" -o jsonpath='{.data.id0AdminSecret}' | base64 -d)
kubectl --context "$CTX" exec "$RELEASE-keycloakx-0" -- bash -c '
  set -e
  K=/opt/keycloak/bin/kcadm.sh
  $K config credentials --server http://localhost:8080 --realm forkable --client id0-admin --secret '"$SEC"' >/dev/null
  ORGID=$($K get organizations -r forkable --fields id,name --format csv --noquotes 2>/dev/null | grep -i "Acme" | head -1 | cut -d, -f1)
  $K update organizations/$ORGID -r forkable -s '"'"'attributes.entitlements=["grid0","word0","file0","pdf0"]'"'"'
  echo "entitlements updated for org $ORGID"
'

for app in file0 pdf0 word0 grid0 gateway; do
  kubectl --context "$CTX" rollout status deploy/"$RELEASE-$app" --timeout=180s
done

cat <<EOF

Suite is up. Open the shell and sign in:

  Shell (gateway):  http://$NODE_IP:$GATEWAY_NODEPORT
  file0 library:    http://$NODE_IP:$FILE0_NODEPORT/app/
  pdf0:             http://$NODE_IP:$PDF0_NODEPORT/app/
  Keycloak:         http://$NODE_IP:32080

Sign in as the seeded org admin:

  email:     admin@acme.test
  password:  $SEED_ADMIN

The launcher lists grid0, word0, file0 and pdf0. Store documents in file0; run the
cross-app render with scripts/smoke-content-plane.sh.

Languages: this profile enables English + te reo Māori (central serving). Open any
app and use the language picker in its chrome to switch — the catalog is fetched at
runtime from the app's /app/i18n volume, not baked into the image. To change the set
(e.g. add Samoan), edit global.i18n.locales in charts/suite/values-kind.yaml to
[en, mi, sm] and re-run this script; the picker updates with no image rebuild.

Capturing the generated credentials (all live in cluster Secrets):

  # shell sign-in password (seeded admin)
  kubectl --context $CTX get secret $RELEASE-kc -o jsonpath='{.data.seedAdminPassword}' | base64 -d; echo
  # Keycloak master admin (user: admin) / bundled KC Postgres / id0-admin client secret
  kubectl --context $CTX get secret $RELEASE-kc -o jsonpath='{.data.adminPassword}'  | base64 -d; echo
  kubectl --context $CTX get secret $RELEASE-kc -o jsonpath='{.data.dbPassword}'     | base64 -d; echo
  kubectl --context $CTX get secret $RELEASE-kc -o jsonpath='{.data.id0AdminSecret}' | base64 -d; echo
  # an app's DB passwords (grid0|word0|pdf0|file0)
  kubectl --context $CTX get secret $RELEASE-file0 -o jsonpath='{.data.POSTGRES_APP_PASSWORD}' | base64 -d; echo

They persist in the cluster, so re-running this script reuses them (it never rotates
an existing password).
EOF
