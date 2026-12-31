#!/bin/zsh
exec > "/Users/cassio/Documents/Xcode Projects/OfficeAgents/vox-measure.log" 2>&1
echo "MEASURE $(date '+%F %T %z')"
echo "--- health 1"; curl -s -m 5 http://127.0.0.1:8809/health; echo
echo "--- amostra 1 $(date '+%T')"
ps -Ao pid,%cpu,%mem,rss,etime,comm -r | head -12
echo "--- vox proc 1"; ps aux | grep -i "[v]oxcpm2_server"
sleep 10
echo "--- health 2"; curl -s -m 5 http://127.0.0.1:8809/health; echo
echo "--- amostra 2 $(date '+%T')"
ps -Ao pid,%cpu,%mem,rss,etime,comm -r | head -12
echo "--- vox proc 2"; ps aux | grep -i "[v]oxcpm2_server"
echo "--- swap"; sysctl vm.swapusage; vm_stat | head -8
echo "--- wav teste"
W="$HOME/Library/Application Support/OfficeAgents/VoxCPM2/teste-narracao.wav"
ls -l "$W" 2>&1; head -c 4 "$W" 2>/dev/null; echo
echo "--- server log tail"
tail -20 "$HOME/Library/Application Support/OfficeAgents/VoxCPM2/server.log" 2>&1
echo "--- iris wav recentes"
find "$HOME/Library/Application Support/OfficeAgents" -name "*.wav" -mmin -180 -exec ls -l {} \; 2>/dev/null | head -20
echo MEASURE_DONE
