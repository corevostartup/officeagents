#!/bin/zsh
exec > "/Users/cassio/Documents/Xcode Projects/OfficeAgents/vox-now.log" 2>&1
echo "TIME $(date '+%Y-%m-%d %H:%M:%S')"
echo HEALTH; curl -s -m 5 http://127.0.0.1:8809/health; echo
for i in 1 2; do echo "SAMPLE $i $(date '+%H:%M:%S')"; ps -axo pid,etime,%cpu,rss,command | grep -i -E 'voxcpm|8809' | grep -v grep; sleep 5; done
echo SERVERLOG; tail -30 "$HOME/Library/Application Support/OfficeAgents/VoxCPM2/server.log" 2>/dev/null
echo WAV20; find "$HOME/Documents/Office" -iname '*.wav' -mmin -20 -exec ls -l {} \; 2>/dev/null
echo WAVIRIS; ls -lt "$HOME/Documents/Office/Escritórios/System Pause Enterprise/Projetos/Sem projeto/Agentes/Iris" 2>/dev/null | head -8
echo DONE
