#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-vs-lic4.out"
curl -s http://127.0.0.1:3900/openapi.json | python3 -c "import sys,json; d=json.load(sys.stdin); print(json.dumps(d['components']['schemas']['AcceptRequest'],indent=1))" > "$OUT" 2>&1
echo DONE >> "$OUT"
