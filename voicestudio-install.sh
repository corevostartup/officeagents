#!/bin/zsh
set -u
LOG="$HOME/Documents/Xcode Projects/OfficeAgents/voicestudio-install.log"
exec > >(tee -a "$LOG") 2>&1
echo "=== VoiceStudio GGUF install $(date) ==="
df -h / | tail -1
DMG="$HOME/Downloads/VoiceStudio-0.6.3-mac-arm64.dmg"
URL="https://github.com/debpalash/VoiceStudio/releases/download/v0.6.3/VoiceStudio-0.6.3-mac-arm64.dmg"
if [ ! -s "$DMG" ]; then
  echo "Baixando DMG oficial..."
  curl -fL --retry 3 -o "$DMG.part" "$URL" && mv "$DMG.part" "$DMG" || { echo "ERRO download DMG"; exit 1; }
fi
ls -lh "$DMG"
if [ ! -d "/Applications/VoiceStudio.app" ]; then
  MNT=$(mktemp -d /tmp/voicestudio.XXXXXX)
  hdiutil attach "$DMG" -mountpoint "$MNT" -nobrowse -quiet || { echo "ERRO montar DMG"; exit 1; }
  APP=$(find "$MNT" -maxdepth 2 -name "*.app" | head -1)
  echo "App no DMG: $APP"
  ditto "$APP" "/Applications/VoiceStudio.app" || { echo "ERRO copiar app"; hdiutil detach "$MNT" -quiet; exit 1; }
  hdiutil detach "$MNT" -quiet
fi
ls -ld "/Applications/VoiceStudio.app"
defaults read "/Applications/VoiceStudio.app/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || true
find "/Applications/VoiceStudio.app" -name "omnivoice-tts-*" -maxdepth 6 -print 2>/dev/null | head -5
# GGUF Q4_K_M pair into default HF hub cache
REV="361609388ae572a820d085185bbbe2a2aac4b30e"
CACHE="$HOME/.cache/huggingface/hub"
HF=""
for c in "$HOME/Library/Application Support/OfficeAgents/VoxCPM2/venv/bin/hf" "$HOME/Library/Application Support/OfficeAgents/Kokoro/venv/bin/hf" "$(command -v hf 2>/dev/null)"; do
  [ -n "$c" ] && [ -x "$c" ] && HF="$c" && break
done
echo "hf CLI: ${HF:-nenhum}"
if [ -n "$HF" ]; then
  "$HF" download Serveurperso/OmniVoice-GGUF omnivoice-base-Q4_K_M.gguf omnivoice-tokenizer-Q4_K_M.gguf --revision "$REV" --cache-dir "$CACHE" || echo "ERRO hf download"
else
  echo "Sem hf CLI; baixando direto para snapshot"
  SNAP="$CACHE/models--Serveurperso--OmniVoice-GGUF/snapshots/$REV"
  mkdir -p "$SNAP" "$CACHE/models--Serveurperso--OmniVoice-GGUF/refs"
  echo "$REV" > "$CACHE/models--Serveurperso--OmniVoice-GGUF/refs/main"
  for f in omnivoice-base-Q4_K_M.gguf omnivoice-tokenizer-Q4_K_M.gguf; do
    [ -s "$SNAP/$f" ] || curl -fL --retry 3 -o "$SNAP/$f.part" "https://huggingface.co/Serveurperso/OmniVoice-GGUF/resolve/$REV/$f" && mv "$SNAP/$f.part" "$SNAP/$f" 2>/dev/null
  done
fi
echo "--- GGUF no cache ---"
find "$CACHE/models--Serveurperso--OmniVoice-GGUF" -name "*.gguf" -exec ls -lh {} \; 2>/dev/null
du -sh "/Applications/VoiceStudio.app" 2>/dev/null
echo "VOICESTUDIO_INSTALL_DONE $(date)"
