#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/vox-diag.log"
{
date
echo ===DU
du -sh ~/.cache/huggingface/* 2>/dev/null
du -sh ~/.cache/huggingface/hub/* 2>/dev/null
echo ===FILES
find ~/.cache/huggingface -type f -exec ls -lT {} + 2>/dev/null | sort -k5 -n -r | head -30
echo ===LINKS
find ~/.cache/huggingface -type l -exec ls -l {} + 2>/dev/null | head -30
echo ===HEALTH
curl -s http://127.0.0.1:8809/health; echo
echo ===PS
ps -Ao pid,%cpu,%mem,rss,etime,comm -r | head -12
ps aux | grep -i voxcpm | grep -v grep
echo ===LOG
tail -40 "$HOME/Library/Application Support/OfficeAgents/VoxCPM2/server.log"
echo ===SPEED1
find ~/.cache/huggingface -name "*.incomplete" -exec stat -f "%z %Sm %N" -t "%H:%M:%S" {} + 2>/dev/null
sleep 30
echo ===SPEED2
date
find ~/.cache/huggingface -name "*.incomplete" -exec stat -f "%z %Sm %N" -t "%H:%M:%S" {} + 2>/dev/null
curl -s http://127.0.0.1:8809/health; echo
} > "$OUT" 2>&1
echo DIAG_DONE
