#!/bin/zsh
# Instala VoxCPM2 isolado, sobe o serviço, testa narração pt-BR e
# compila o OfficeAgents. Log único: voxcpm2-install.log
set -u
BASE="$HOME/Library/Application Support/OfficeAgents/VoxCPM2"
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
mkdir -p "$BASE"
LOG="$BASE/voxcpm2-install.log"
exec > >(tee -a "$LOG") 2>&1
echo "START $(date '+%Y-%m-%d %H:%M:%S')"
PY=""
for c in python3.12 python3.11 python3.10 python3; do
  p=$(command -v $c 2>/dev/null) || continue
  v=$($p -c 'import sys;print(f"{sys.version_info[0]}.{sys.version_info[1]}")' 2>/dev/null)
  case "$v" in 3.10|3.11|3.12) PY=$p; break;; esac
done
if [ -z "$PY" ]; then
  echo "Sem Python 3.10-3.12; baixando uv + Python 3.12 isolado..."
  cd "$BASE" || exit 1
  curl -fsSL -o uv.tar.gz https://github.com/astral-sh/uv/releases/latest/download/uv-aarch64-apple-darwin.tar.gz || exit 1
  tar xzf uv.tar.gz && UV=$(find "$BASE" -name uv -type f | head -1)
  "$UV" python install 3.12 || exit 1
  PY=$("$UV" python find 3.12)
fi
echo "Python: $PY $($PY --version)"
[ -x "$BASE/venv/bin/python" ] || "$PY" -m venv "$BASE/venv" || exit 1
"$BASE/venv/bin/pip" install -q --upgrade pip || exit 1
echo "Instalando voxcpm + soundfile (pode demorar)..."
"$BASE/venv/bin/pip" install "torch==2.8.0" "torchaudio==2.8.0" voxcpm soundfile || exit 1
"$BASE/venv/bin/python" -c "from voxcpm import VoxCPM; print('VOXCPM_IMPORT_OK')" || exit 1
cp "$PROJ/voxcpm2_server.py" "$BASE/voxcpm2_server.py"
cat > "$BASE/iniciar.sh" <<EOF
#!/bin/zsh
exec "$BASE/venv/bin/python" "$BASE/voxcpm2_server.py"
EOF
chmod +x "$BASE/iniciar.sh"
# Para instância antiga e sobe nova em segundo plano
pkill -f voxcpm2_server.py 2>/dev/null; sleep 1
nohup "$BASE/venv/bin/python" "$BASE/voxcpm2_server.py" > "$BASE/server.log" 2>&1 &
echo $! > "$BASE/server.pid"
for i in $(seq 1 30); do
  curl -fsS http://127.0.0.1:8809/health && break; sleep 2
done
echo
echo "Gerando narração de teste pt-BR (1ª vez baixa o modelo, vários GB)..."
curl -fsS --max-time 1800 -X POST http://127.0.0.1:8809/narrate \
  -H 'Content-Type: application/json' \
  -d '{"text":"Olá! Eu sou a voz do VoxCPM2, narrando em português para o canal.","voice_description":"voz masculina brasileira, clara e natural, tom de narrador"}' \
  -o "$BASE/teste-narracao.wav" || { echo "TESTE_FALHOU"; tail -20 "$BASE/server.log"; exit 1; }
ls -l "$BASE/teste-narracao.wav"
head -c 4 "$BASE/teste-narracao.wav"; echo
echo "VOXCPM_TEST_OK"
echo "Compilando OfficeAgents..."
zsh "$PROJ/build-officeagents.sh"; echo "OA_BUILD_EXIT=$?"
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
