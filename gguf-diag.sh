#!/bin/zsh
{
echo "DATE $(date)"
echo "-- port 3900 listener --"
lsof -nP -iTCP:3900 -sTCP:LISTEN || echo NO_LISTENER_3900
echo "-- health root --"
curl -sS -m 3 -w '\nHTTP %{http_code}\n' http://127.0.0.1:3900/health || echo HEALTH_FAIL
echo "-- health gguf --"
curl -sS -m 3 -w '\nHTTP %{http_code}\n' http://127.0.0.1:3900/gguf/health || echo GGUF_HEALTH_FAIL
echo "-- apps --"
ls -d /Applications/*[Vv]oice* ~/Applications/*[Vv]oice* 2>/dev/null || echo NO_VOICE_APP
echo "-- processes --"
pgrep -fl -i 'voicestudio|omnivoice|gguf' || echo NO_PROCESS
echo "-- model files in support --"
find "$HOME/Library/Application Support" -maxdepth 4 \( -iname '*voicestudio*' -o -iname '*omnivoice*' -o -iname '*.gguf' \) 2>/dev/null | head -20
echo DONE
} > "$(dirname "$0")/gguf-diag.log" 2>&1
