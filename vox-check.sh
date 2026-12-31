#!/bin/zsh
BASE="$HOME/Library/Application Support/OfficeAgents/VoxCPM2"
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
{
echo "CHECK $(date '+%H:%M:%S')"
echo "--- AMOSTRA1 ---"
du -sh ~/.cache/huggingface/hub/blobs ~/.cache/huggingface/hub/models--openbmb--VoxCPM2 2>/dev/null
find ~/.cache/huggingface -name "*.incomplete" | wc -l
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
sleep 30
echo "--- AMOSTRA2 $(date '+%H:%M:%S') ---"
du -sh ~/.cache/huggingface/hub/blobs ~/.cache/huggingface/hub/models--openbmb--VoxCPM2 2>/dev/null
find ~/.cache/huggingface -name "*.incomplete" | wc -l
curl -s --max-time 5 http://127.0.0.1:8809/health; echo
echo "--- SNAPSHOT FILES ---"
ls -lL ~/.cache/huggingface/hub/models--openbmb--VoxCPM2/snapshots/*/ 2>/dev/null
echo "--- PS ---"
ps aux | grep -i voxcpm | grep -v grep
echo "--- SERVER LOG TAIL 120 ---"
tail -120 "$BASE/server.log"
echo "CHECK_DONE"
} > "$PROJ/vox-check.log" 2>&1
