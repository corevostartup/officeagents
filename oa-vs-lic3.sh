#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-vs-lic3.out"
: > "$OUT"
curl -s http://127.0.0.1:3900/openapi.json | python3 -c "import sys,json; d=json.load(sys.stdin); print(json.dumps(d['paths']['/models/licenses/accept'],indent=1)); print(json.dumps(d['paths']['/models/licenses/details/{repo_id}'],indent=1))" >> "$OUT" 2>&1
curl -s "http://127.0.0.1:3900/models/licenses/details/Serveurperso%2FOmniVoice-GGUF" >> "$OUT" 2>&1; echo >> "$OUT"
curl -s "http://127.0.0.1:3900/models/licenses/acceptance/Serveurperso%2FOmniVoice-GGUF" >> "$OUT" 2>&1; echo >> "$OUT"
echo DONE >> "$OUT"
