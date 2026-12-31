#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-vs-lic2.out"
curl -s http://127.0.0.1:3900/openapi.json | python3 -c "import sys,json; d=json.load(sys.stdin); [print(p, list(v.keys())) for p,v in d['paths'].items() if any(k in p.lower() for k in ['licen','catalog','model'])]" > "$OUT" 2>&1
echo DONE >> "$OUT"
