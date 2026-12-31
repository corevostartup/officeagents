#!/bin/zsh
BASE="$HOME/Library/Application Support/OfficeAgents/VoxCPM2"
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
LOG="$PROJ/vox-fix.log"
exec > "$LOG" 2>&1
echo "START $(date '+%Y-%m-%d %H:%M:%S')"
echo "--- DU ---"
du -sh ~/.cache/huggingface/hub/* 2>/dev/null
echo "--- INCOMPLETE ---"
find ~/.cache/huggingface -name "*.incomplete" -exec stat -f "%z %Sm %N" -t "%H:%M:%S" {} + 2>/dev/null
echo "--- HEALTH ---"
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
echo "--- PS ---"
ps aux | grep -i voxcpm | grep -v grep
echo "--- SPEED 15s ---"
S1=$(find ~/.cache/huggingface -name "*.incomplete" -exec stat -f %z {} + 2>/dev/null | awk '{s+=$1} END {print s+0}')
sleep 15
S2=$(find ~/.cache/huggingface -name "*.incomplete" -exec stat -f %z {} + 2>/dev/null | awk '{s+=$1} END {print s+0}')
echo "incomplete_bytes $S1 -> $S2 delta=$((S2-S1)) em 15s"
echo "--- PARANDO SERVICO (preserva cache) ---"
pkill -f voxcpm2_server.py 2>/dev/null; sleep 2
ps aux | grep -i voxcpm | grep -v grep || echo "servico parado"
echo "--- HF_TRANSFER ---"
"$BASE/venv/bin/pip" install -q hf_transfer && echo HF_TRANSFER_OK || echo HF_TRANSFER_FALHOU
echo "--- DOWNLOAD ACELERADO snapshot_download ---"
HF_HUB_ENABLE_HF_TRANSFER=1 "$BASE/venv/bin/python" - <<'PY'
from huggingface_hub import snapshot_download
import time
t=time.time()
p=snapshot_download("openbmb/VoxCPM2", max_workers=8)
print("SNAPSHOT_OK", p, "segundos", round(time.time()-t))
PY
echo "DOWNLOAD_EXIT=$?"
echo "--- DU DEPOIS ---"
du -sh ~/.cache/huggingface/hub/* 2>/dev/null
find ~/.cache/huggingface -name "*.incomplete" -exec stat -f "%z %N" {} + 2>/dev/null || true
echo "--- SUBINDO SERVICO ---"
cp "$PROJ/voxcpm2_server.py" "$BASE/voxcpm2_server.py" 2>/dev/null
nohup "$BASE/venv/bin/python" "$BASE/voxcpm2_server.py" > "$BASE/server.log" 2>&1 &
echo $! > "$BASE/server.pid"
for i in $(seq 1 30); do curl -fsS --max-time 3 http://127.0.0.1:8809/health && break; sleep 2; done; echo
echo "--- NARRACAO TESTE ---"
curl -fsS --max-time 1800 -X POST http://127.0.0.1:8809/narrate \
  -H 'Content-Type: application/json' \
  -d '{"text":"Olá! Eu sou a voz do VoxCPM2, narrando em português para o canal.","voice_description":"voz masculina brasileira, clara e natural, tom de narrador"}' \
  -o "$BASE/teste-narracao.wav" && echo NARRATE_OK || echo NARRATE_FALHOU
ls -l "$BASE/teste-narracao.wav" 2>/dev/null
head -c 4 "$BASE/teste-narracao.wav" 2>/dev/null; echo
echo "--- HEALTH FINAL ---"
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
tail -30 "$BASE/server.log"
echo "VOX_FIX_DONE $(date '+%Y-%m-%d %H:%M:%S')"
