#!/bin/zsh
LOG="$HOME/Documents/Xcode Projects/OfficeAgents/vox-cancel.log"
exec > "$LOG" 2>&1
echo "TIME $(date '+%Y-%m-%d %H:%M:%S')"
echo "=== BEFORE health ==="
curl -s -m 3 http://127.0.0.1:8809/health; echo " curl_exit=$?"
echo "=== BEFORE listener 8809 ==="
lsof -nP -iTCP:8809 -sTCP:LISTEN
echo "=== BEFORE vm_stat wired ==="
vm_stat | egrep 'page size|Pages wired down|Pages free|Pages active|Pages inactive|Pages occupied by compressor'
echo "=== BEFORE swap ==="
sysctl vm.swapusage
PIDS=$(lsof -t -nP -iTCP:8809 -sTCP:LISTEN | sort -u)
echo "PIDS=$PIDS"
for pid in $PIDS; do ps -p $pid -o pid,ppid,%cpu,rss,etime,command; done
# kill only listener pids whose command mentions voxcpm
for pid in $PIDS; do
  CMD=$(ps -p $pid -o command=)
  echo "check $pid $CMD"
  case "$CMD" in *voxcpm*|*VoxCPM*) kill $pid; echo "TERM $pid";; *) echo "SKIP non-vox $pid";; esac
done
sleep 3
PIDS2=$(lsof -t -nP -iTCP:8809 -sTCP:LISTEN | sort -u)
echo "PIDS_AFTER_TERM=$PIDS2"
for pid in $PIDS2; do
  CMD=$(ps -p $pid -o command=)
  case "$CMD" in *voxcpm*|*VoxCPM*) kill -9 $pid; echo "KILL9 $pid";; esac
done
sleep 2
echo "=== AFTER health ==="
curl -s -m 3 http://127.0.0.1:8809/health; echo " curl_exit=$?"
echo "=== AFTER listener ==="
lsof -nP -iTCP:8809 -sTCP:LISTEN; echo "lsof_exit=$?"
echo "=== AFTER vm_stat wired ==="
vm_stat | egrep 'page size|Pages wired down|Pages free|Pages active|Pages inactive|Pages occupied by compressor'
echo "=== AFTER swap ==="
sysctl vm.swapusage
echo "=== Iris wav recent ==="
find "$HOME/Documents/Office" -iname '*.wav' -mmin -60 -print 2>/dev/null | head -20
ls -lt "$HOME/Documents/Office/Escritórios/System Pause Enterprise/Projetos/Sem projeto/Agentes/Iris" 2>/dev/null | head -15
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
