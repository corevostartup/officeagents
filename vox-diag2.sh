#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/vox-diag2.log"
{
echo "TIME $(date '+%F %T %Z')"
echo "HEALTH $(curl -s -m 5 http://127.0.0.1:8809/health)"
echo "--PS1--"; ps -Ao pid,%cpu,%mem,rss,etime,comm | sort -k2 -nr | head -15
echo "--VOX--"; ps -Ao pid,%cpu,%mem,rss,etime,command | grep -i -E 'voxcpm|8809' | grep -v grep
echo "--SWAP--"; sysctl vm.swapusage; uptime; sysctl -n hw.memsize
echo "--VMSTAT--"; vm_stat | head -20
sleep 10
echo "TIME2 $(date '+%F %T %Z')"
echo "HEALTH2 $(curl -s -m 5 http://127.0.0.1:8809/health)"
echo "--PS2--"; ps -Ao pid,%cpu,%mem,rss,etime,comm | sort -k2 -nr | head -15
echo "--VOX2--"; ps -Ao pid,%cpu,%mem,rss,etime,command | grep -i -E 'voxcpm|8809' | grep -v grep
echo "--SWAP2--"; sysctl vm.swapusage
echo "--SERVERLOG--"; tail -40 "$HOME/Library/Application Support/OfficeAgents/VoxCPM2/server.log" 2>&1
echo "--WAV--"; find "$HOME/Documents/Office" -name '*.wav' -mmin -60 -exec ls -l {} \; 2>/dev/null
echo DONE
} > "$OUT" 2>&1
cat "$OUT"
