#!/usr/bin/env bash
#
# smoke-content-plane.sh — prove the cross-app content plane on the local kind suite:
# store a document in file0, render it with pdf0, and show the derived `pdf`
# rendition appear back on the SAME file0 document (no download/upload).
#
# Uses a password-grant token for the seeded org admin (the same token the gateway
# would mint via the browser auth-code flow — same aud + organization claim).
set -euo pipefail

CTX=${CTX:-kind-suite}
RELEASE=${RELEASE:-acme}
NODE_IP=$(kubectl --context "$CTX" get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
KC="http://$NODE_IP:32080"
F0="http://$NODE_IP:32083"
P0="http://$NODE_IP:32084"
EMAIL=${EMAIL:-admin@acme.test}
PASSWORD=${PASSWORD:-$(kubectl --context "$CTX" get secret "$RELEASE-kc" -o jsonpath='{.data.seedAdminPassword}' | base64 -d)}

echo ">> getting a suite token for $EMAIL"
TOK=$(curl -s --max-time 10 -X POST "$KC/realms/forkable/protocol/openid-connect/token" \
  -d grant_type=password -d client_id=suite -d "username=$EMAIL" -d "password=$PASSWORD" -d scope=openid \
  | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')
[ -n "$TOK" ] || { echo "no token — check credentials"; exit 1; }

echo ">> generating a small unsigned demo PDF"
PDF=$(mktemp --suffix=.pdf)
python3 - "$PDF" <<'PY'
import sys
objs=[b"<< /Type /Catalog /Pages 2 0 R >>",
      b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>"]
s=b"BT /F1 24 Tf 72 700 Td (Hello from the content plane) Tj ET"
objs.append(b"<< /Length %d >>\nstream\n%s\nendstream"%(len(s),s))
objs.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
out=b"%PDF-1.4\n"; offs=[]
for i,o in enumerate(objs,1):
    offs.append(len(out)); out+=b"%d 0 obj\n%s\nendobj\n"%(i,o)
xref=len(out); out+=b"xref\n0 %d\n0000000000 65535 f \n"%(len(objs)+1)
for off in offs: out+=("%010d 00000 n \n"%off).encode()
out+=b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n"%(len(objs)+1,xref)
open(sys.argv[1],"wb").write(out)
PY

echo ">> file0: create a document"
DID=$(curl -s -X POST "$F0/v1/documents" -H "Authorization: Bearer $TOK" \
  -H "x-filename: hello.pdf" -H "x-content-type: application/pdf" --data-binary @"$PDF" \
  | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')
echo "   document $DID"

echo ">> pdf0: doc.render over that file0 document"
curl -s -X POST "$P0/v1/file0/documents/$DID/render" -H "Authorization: Bearer $TOK"; echo

echo ">> file0: renditions now on the document (expect original + a derived pdf)"
curl -s -H "Authorization: Bearer $TOK" "$F0/v1/documents/$DID/renditions" | python3 -m json.tool
rm -f "$PDF"
