#!/bin/zsh
OUT="/Users/cassio/Documents/Xcode Projects/OfficeAgents/cpu-check.log"
{
date
echo TOP
ps -Ao pid,%cpu,%mem,rss,etime,comm -r | head -16
echo COUNTS
pgrep -fl 'OfficeAgents|Muse.app|voxcpm|xcodebuild|swiftc|Cursor'
echo SWAP
sysctl vm.swapusage
vm_stat | head -8
echo MEM
memory_pressure | head -5
echo HEALTH
curl -s -m 3 http://127.0.0.1:8809/health; echo
echo LOAD
uptime
} > "$OUT" 2>&1
echo CPU_CHECK_DONE
cat "$OUT"
