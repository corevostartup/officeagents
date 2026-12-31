#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-vs-licence.out"
: > "$OUT"
for p in /health /openapi.json /docs /v1/models /models /api/models /api/catalogue /api/model-catalogue; do echo "== $p" >> "$OUT"; curl -s -m 5 -w "\nHTTP %{http_code}\n" "http://127.0.0.1:3900$p" | head -c 4000 >> "$OUT"; echo >> "$OUT"; done
echo DONE >> "$OUT"
