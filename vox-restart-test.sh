#!/bin/zsh
BASE="$HOME/Library/Application Support/OfficeAgents/VoxCPM2"
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
{
echo "RESTART_TEST $(date '+%H:%M:%S')"
pkill -f voxcpm2_server.py 2>/dev/null; sleep 2
cp "$PROJ/voxcpm2_server.py" "$BASE/voxcpm2_server.py"
nohup "$BASE/venv/bin/python" "$BASE/voxcpm2_server.py" > "$BASE/server.log" 2>&1 &
echo $! > "$BASE/server.pid"
for i in $(seq 1 30); do curl -fsS --max-time 3 http://127.0.0.1:8809/health && break; sleep 2; done; echo
curl -sS --max-time 1200 -X POST http://127.0.0.1:8809/narrate \
  -H 'Content-Type: application/json' \
  -d '{"text":"Olá! Eu sou a voz do VoxCPM2, narrando em português para o canal.","voice_description":"voz masculina brasileira, clara e natural, tom de narrador"}' \
  -o "$BASE/teste-narracao.wav" -w "HTTP=%{http_code} bytes=%{size_download} tempo=%{time_total}\n"
ls -l "$BASE/teste-narracao.wav"
head -c 4 "$BASE/teste-narracao.wav"; echo
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
tail -40 "$BASE/server.log"
echo RESTART_TEST_DONE
} > "$PROJ/vox-restart-test.log" 2>&1
