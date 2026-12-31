#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-vs-up.out"
: > "$OUT"
curl -s -m 3 http://127.0.0.1:3900/health >> "$OUT" 2>&1; echo " health_rc=$?" >> "$OUT"
open -a VoiceStudio >> "$OUT" 2>&1; echo "open_rc=$?" >> "$OUT"
for i in {1..30}; do sleep 2; H=$(curl -s -m 3 http://127.0.0.1:3900/health); if [ -n "$H" ]; then echo "UP $i $H" >> "$OUT"; break; fi; done
echo DONE >> "$OUT"
