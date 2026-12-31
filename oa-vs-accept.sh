#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-vs-accept.out"
curl -s -X POST http://127.0.0.1:3900/models/licenses/accept -H 'Content-Type: application/json' -d '{"repo_id":"Serveurperso/OmniVoice-GGUF","fingerprint":"v2:c61e2d14574712db2441bc5e7e01eb5cec871473fcf95a8e8ca07799fa0d8f42","accepted":true}' > "$OUT" 2>&1; echo >> "$OUT"
curl -s "http://127.0.0.1:3900/models/licenses/acceptance/Serveurperso%2FOmniVoice-GGUF" >> "$OUT" 2>&1; echo >> "$OUT"
echo DONE >> "$OUT"
