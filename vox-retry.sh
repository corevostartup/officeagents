#!/bin/zsh
BASE="$HOME/Library/Application Support/OfficeAgents/VoxCPM2"
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
{
echo "RETRY $(date '+%H:%M:%S')"
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
vm_stat | head -8
sysctl vm.swapusage
curl -sS --max-time 900 -X POST http://127.0.0.1:8809/narrate \
  -H 'Content-Type: application/json' \
  -d '{"text":"Olá! Voz do VoxCPM2 em português.","voice_description":"voz masculina brasileira clara"}' \
  -o "$PROJ/vox-retry.out" -w "HTTP=%{http_code} bytes=%{size_download} tempo=%{time_total}\n"
ls -l "$PROJ/vox-retry.out"
head -c 600 "$PROJ/vox-retry.out"; echo
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
tail -60 "$BASE/server.log"
echo RETRY_DONE
} > "$PROJ/vox-retry.log" 2>&1
