#!/bin/zsh
# 1) Cancela VoxCPM2 (só ele) e mede memória. 2) Instala Kokoro
# leve, testa frase cronometrada. 3) Compila + commit/push.
set -u
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
BASE="$HOME/Library/Application Support/OfficeAgents/Kokoro"
mkdir -p "$BASE"
LOG="$PROJ/kokoro-install.log"
exec > >(tee "$LOG") 2>&1
echo "START $(date '+%Y-%m-%d %H:%M:%S')"

echo "=== VOX BEFORE health ==="
curl -s -m 3 http://127.0.0.1:8809/health; echo " curl_exit=$?"
lsof -nP -iTCP:8809 -sTCP:LISTEN
echo "=== BEFORE wired/swap ==="
vm_stat | egrep 'page size|Pages wired down|Pages free'
sysctl vm.swapusage
PIDS=$(lsof -t -nP -iTCP:8809 -sTCP:LISTEN | sort -u)
echo "VOX_PIDS=$PIDS"
for pid in $PIDS; do
  CMD=$(ps -p $pid -o command=); echo "check $pid $CMD"
  case "$CMD" in *voxcpm*|*VoxCPM*) kill $pid; echo "TERM $pid";; *) echo "SKIP $pid";; esac
done
sleep 3
for pid in $(lsof -t -nP -iTCP:8809 -sTCP:LISTEN | sort -u); do
  CMD=$(ps -p $pid -o command=)
  case "$CMD" in *voxcpm*|*VoxCPM*) kill -9 $pid; echo "KILL9 $pid";; esac
done
sleep 2
echo "=== VOX AFTER health ==="
curl -s -m 3 http://127.0.0.1:8809/health; echo " curl_exit=$?"
lsof -nP -iTCP:8809 -sTCP:LISTEN; echo "lsof_exit=$?"
echo "=== AFTER wired/swap ==="
vm_stat | egrep 'page size|Pages wired down|Pages free'
sysctl vm.swapusage
echo "VOX_CANCELLED"

# Python: reusa o do Vox se existir, senão procura 3.10-3.12
PY=""
VOXPY="$HOME/Library/Application Support/OfficeAgents/VoxCPM2/venv/bin/python"
[ -x "$VOXPY" ] && PY="$VOXPY"
if [ -z "$PY" ]; then
  for c in python3.12 python3.11 python3.10 python3; do
    p=$(command -v $c 2>/dev/null) || continue
    v=$($p -c 'import sys;print(f"{sys.version_info[0]}.{sys.version_info[1]}")' 2>/dev/null)
    case "$v" in 3.10|3.11|3.12) PY=$p; break;; esac
  done
fi
[ -n "$PY" ] || { echo "SEM_PYTHON"; exit 1; }
echo "Python base: $PY $($PY --version)"
[ -x "$BASE/venv/bin/python" ] || "$PY" -m venv "$BASE/venv" || exit 1
"$BASE/venv/bin/pip" install -q --upgrade pip || exit 1
echo "Instalando kokoro-onnx + soundfile..."
"$BASE/venv/bin/pip" install -q kokoro-onnx soundfile || exit 1
"$BASE/venv/bin/python" -c "from kokoro_onnx import Kokoro; print('KOKORO_IMPORT_OK')" || exit 1
REL="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1"
[ -s "$BASE/kokoro-v1.0.int8.onnx" ] || curl -fsSL -o "$BASE/kokoro-v1.0.int8.onnx" "$REL/kokoro-v1.0.int8.onnx" || exit 1
[ -s "$BASE/voices-v1.0.bin" ] || curl -fsSL -o "$BASE/voices-v1.0.bin" "$REL/voices-v1.0.bin" || exit 1
ls -l "$BASE/kokoro-v1.0.int8.onnx" "$BASE/voices-v1.0.bin"
cp "$PROJ/kokoro_server.py" "$BASE/kokoro_server.py"
cat > "$BASE/iniciar.sh" <<EOF
#!/bin/zsh
# Sobe o Kokoro se não estiver no ar (não duplica).
curl -s -m 2 http://127.0.0.1:8810/health >/dev/null && exit 0
nohup "$BASE/venv/bin/python" "$BASE/kokoro_server.py" >> "$BASE/server.log" 2>&1 &
echo \$! > "$BASE/server.pid"
EOF
chmod +x "$BASE/iniciar.sh"
pkill -f kokoro_server.py 2>/dev/null; sleep 1
zsh "$BASE/iniciar.sh"
for i in $(seq 1 30); do curl -fsS http://127.0.0.1:8810/health && break; sleep 1; done; echo
echo "=== TESTE frase cronometrada pm_alex ==="
T0=$(python3 -c 'import time;print(time.time())')
curl -fsS --max-time 120 -X POST http://127.0.0.1:8810/narrate \
  -H 'Content-Type: application/json' \
  -d '{"text":"Olá! Eu sou a voz do Kokoro, narrando em português brasileiro para o canal.","voice":"pm_alex","lang":"pt-br"}' \
  -o "$BASE/teste-narracao-pm_alex.wav" || { echo "TESTE_FALHOU"; tail -20 "$BASE/server.log"; exit 1; }
T1=$(python3 -c 'import time;print(time.time())')
python3 -c "print(f'KOKORO_TEST_SECS={$T1-$T0:.2f}')"
ls -l "$BASE/teste-narracao-pm_alex.wav"; head -c 4 "$BASE/teste-narracao-pm_alex.wav"; echo
"$BASE/venv/bin/python" -c "import soundfile as sf; i=sf.info('$BASE/teste-narracao-pm_alex.wav'); print('WAV_OK sr=',i.samplerate,'dur=',round(i.duration,2))"
echo "=== TESTE pm_santa ==="
curl -fsS --max-time 120 -X POST http://127.0.0.1:8810/narrate \
  -H 'Content-Type: application/json' \
  -d '{"text":"Teste de voz masculina brasileira, rápida e local.","voice":"pm_santa","lang":"pt-br"}' \
  -o "$BASE/teste-narracao-pm_santa.wav" && ls -l "$BASE/teste-narracao-pm_santa.wav" && echo "PM_SANTA_OK"
curl -s http://127.0.0.1:8810/health; echo
echo "KOKORO_TEST_OK"

echo "=== Iris wav recentes ==="
find "$HOME/Documents/Office" -iname '*.wav' -mmin -90 -print 2>/dev/null | head -10

echo "=== BUILD ==="
cd "$PROJ" || exit 1
wc -c OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
zsh build-officeagents.sh; echo "OA_BUILD_EXIT=$?"
tail -8 officeagents-build.log
ls -l "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo "=== COMMIT ==="
git add -A -- . ':(exclude)kokoro-install.log' ':(exclude)vox-cancel.sh'
git status --short
if git diff --cached --name-only | grep -Eiq 'keys\.json|^\.env$|secret|cofre'; then
  echo OA_SECRET_BLOCKED
else
  git commit -m "Kokoro narracao local rapida padrao, Vox sob pedido" || echo NOTHING_TO_COMMIT
  git push origin main; echo "OA_PUSH_EXIT=$?"
fi
git log -1 --oneline; git branch --show-current
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
