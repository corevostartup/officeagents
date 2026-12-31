#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > oa-gguf-endpoint.log 2>&1
echo "== probe VoiceStudio =="
for p in /health /v1/models /models /v1/audio/voices /openapi.json; do
  echo "--- $p"
  curl -s -m 5 -w "\nHTTP %{http_code}\n" "http://127.0.0.1:3900$p" | head -c 1200; echo
done
echo "== git status =="
git status --short
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
git add OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
git commit -m "VoiceStudio GGUF endpoint real 3900 health e v1 audio speech" || true
git push origin main; echo PUSH_RC=$?
git log -1 --oneline
ls -l "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo DONE $(date)
