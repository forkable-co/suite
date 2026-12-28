#!/usr/bin/env bash
#
# kind-local-content-plane.sh — add the content-plane pair (file0 + pdf0) to an
# already-running local suite on kind, and wire them into the shell.
#
# Prerequisites:
#   * A kind cluster `kind-suite` with the umbrella release `acme` already installed
#     (Keycloak + id0 + gateway + word0 + grid0), reachable at the node IP's
#     NodePorts (the way `helm install acme charts/suite` sets it up for local use).
#   * file0 and pdf0 checked out as sibling repos (override with FILE0_DIR/PDF0_DIR),
#     on the branches that carry the content-plane work
#     (file0 feat/id0-identity, pdf0 feat/file0-client) until those merge.
#   * docker, kind, kubectl, helm, openssl on PATH.
#
# It is safe to re-run: helm upgrade --install is idempotent and the entitlement /
# gateway updates converge.
set -euo pipefail

CTX=${CTX:-kind-suite}
KIND_CLUSTER=${KIND_CLUSTER:-suite}
RELEASE=${RELEASE:-acme}
FILE0_DIR=${FILE0_DIR:-"$(cd "$(dirname "$0")/../../file0" && pwd)"}
PDF0_DIR=${PDF0_DIR:-"$(cd "$(dirname "$0")/../../pdf0" && pwd)"}
SUITE_CHART=${SUITE_CHART:-"$(cd "$(dirname "$0")/../charts/suite" && pwd)"}
FILE0_NODEPORT=${FILE0_NODEPORT:-32083}
PDF0_NODEPORT=${PDF0_NODEPORT:-32084}
KC_NODEPORT=${KC_NODEPORT:-32080}

NODE_IP=$(kubectl --context "$CTX" get nodes \
  -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
KC="http://$NODE_IP:$KC_NODEPORT"
JWKS="$KC/realms/forkable/protocol/openid-connect/certs"
ISSUER="$KC/realms/forkable"
echo ">> node IP $NODE_IP; Keycloak $KC"

# --- 1. Build the two images and load them into kind ----------------------------
echo ">> building images"
( cd "$FILE0_DIR" && docker build -t file0:local . )
( cd "$PDF0_DIR"  && docker build -t pdf0:local  . )
kind load docker-image file0:local pdf0:local --name "$KIND_CLUSTER"

# --- 2. Install file0 (the document service) ------------------------------------
# One stable password per app DB; reused across re-runs if the release exists.
f0_su=$(kubectl --context "$CTX" get secret file0 -o jsonpath='{.data.POSTGRES_SUPERUSER_PASSWORD}' 2>/dev/null | base64 -d || openssl rand -hex 16)
f0_app=$(kubectl --context "$CTX" get secret file0 -o jsonpath='{.data.POSTGRES_APP_PASSWORD}' 2>/dev/null | base64 -d || openssl rand -hex 16)
helm --kube-context "$CTX" upgrade --install file0 "$FILE0_DIR/charts/file0" \
  --set fullnameOverride=file0 \
  --set image.repository=file0 --set image.tag=local --set image.pullPolicy=Never \
  --set service.type=NodePort \
  --set postgresql.superuserPassword="$f0_su" --set postgresql.appPassword="$f0_app" \
  --set id0.jwksUrl="$JWKS" --set id0.issuer="$ISSUER" --set id0.audience=0-suite

# --- 3. Install pdf0 as a file0 client ------------------------------------------
p0_su=$(kubectl --context "$CTX" get secret pdf0 -o jsonpath='{.data.POSTGRES_SUPERUSER_PASSWORD}' 2>/dev/null | base64 -d || openssl rand -hex 16)
p0_app=$(kubectl --context "$CTX" get secret pdf0 -o jsonpath='{.data.POSTGRES_APP_PASSWORD}' 2>/dev/null | base64 -d || openssl rand -hex 16)
helm --kube-context "$CTX" upgrade --install pdf0 "$PDF0_DIR/charts/pdf0" \
  --set fullnameOverride=pdf0 \
  --set image.repository=pdf0 --set image.tag=local --set image.pullPolicy=Never \
  --set service.type=NodePort \
  --set postgresql.superuserPassword="$p0_su" --set postgresql.appPassword="$p0_app" \
  --set id0.jwksUrl="$JWKS" --set id0.issuer="$ISSUER" --set id0.audience=0-suite \
  --set env.FILE0_URL="http://file0:8100" --set env.MAX_CONNECTIONS="10"

# --- 3b. Wire FILE0_URL onto the umbrella's word0/grid0 -------------------------
# These run inside the `acme` umbrella release, so their FILE0_URL comes from the
# umbrella chart (charts/suite/values.yaml sets it for word0/grid0/pdf0) — not a
# post-install `kubectl set env`. A fresh `helm install acme charts/suite` already
# carries it; for an umbrella installed before that value existed, layer it on with
# --reuse-values (which keeps the existing release's values + enabled set, and only
# adds these two env entries). `helm dependency build` makes the local chart's
# subcharts resolvable first.
helm --kube-context "$CTX" dependency build "$SUITE_CHART" >/dev/null
helm --kube-context "$CTX" upgrade "$RELEASE" "$SUITE_CHART" --reuse-values \
  --set word0.env.FILE0_URL="http://file0:8100" \
  --set grid0.env.FILE0_URL="http://file0:8100"

# --- 4. Pin stable NodePorts so the shell URLs don't move -----------------------
kubectl --context "$CTX" patch svc file0 -p \
  "{\"spec\":{\"ports\":[{\"name\":\"http\",\"port\":8100,\"targetPort\":\"http\",\"nodePort\":$FILE0_NODEPORT}]}}"
kubectl --context "$CTX" patch svc pdf0 -p \
  "{\"spec\":{\"ports\":[{\"name\":\"http\",\"port\":8099,\"targetPort\":\"http\",\"nodePort\":$PDF0_NODEPORT}]}}"

# --- 5. Entitle the org to file0 + pdf0 -----------------------------------------
# The seeder only sets entitlements when it CREATES the org, so update the existing
# org's attribute directly via kcadm (as the id0-admin service account).
SEC=$(kubectl --context "$CTX" get secret "$RELEASE-kc" -o jsonpath='{.data.id0AdminSecret}' | base64 -d)
kubectl --context "$CTX" exec "$RELEASE-keycloakx-0" -- bash -c '
  set -e
  K=/opt/keycloak/bin/kcadm.sh
  $K config credentials --server http://localhost:8080 --realm forkable --client id0-admin --secret '"$SEC"' >/dev/null
  ORGID=$($K get organizations -r forkable --fields id,name --format csv --noquotes 2>/dev/null | grep -i "Acme" | head -1 | cut -d, -f1)
  $K update organizations/$ORGID -r forkable -s '"'"'attributes.entitlements=["grid0","word0","file0","pdf0"]'"'"'
  echo "entitlements updated for org $ORGID"
'

# --- 6. Add file0 + pdf0 to the shell app launcher ------------------------------
kubectl --context "$CTX" set env deploy/"$RELEASE"-gateway GATEWAY_APPS="[\
{\"key\":\"grid0\",\"name\":\"grid0\",\"url\":\"http://$NODE_IP:32081\"},\
{\"key\":\"word0\",\"name\":\"word0\",\"url\":\"http://$NODE_IP:32082\"},\
{\"key\":\"file0\",\"name\":\"file0\",\"url\":\"http://$NODE_IP:$FILE0_NODEPORT\"},\
{\"key\":\"pdf0\",\"name\":\"pdf0\",\"url\":\"http://$NODE_IP:$PDF0_NODEPORT\"}]"

kubectl --context "$CTX" rollout status deploy/file0 --timeout=120s
kubectl --context "$CTX" rollout status deploy/pdf0 --timeout=180s

cat <<EOF

Content plane is up. Open the shell and sign in:

  Shell (gateway):  http://$NODE_IP:32090
  file0 library:    http://$NODE_IP:$FILE0_NODEPORT/app/
  pdf0:             http://$NODE_IP:$PDF0_NODEPORT/app/
  Keycloak:         $KC   (admin / see 'helm get values $RELEASE')

  Sign in as the seeded org admin (admin@acme.test). The launcher now lists
  grid0, word0, file0 and pdf0. Store documents in file0; run the cross-app
  render with scripts/smoke-content-plane.sh.
EOF
