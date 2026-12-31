#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
stat -f "%z %Sm %N" "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents" build/Release/OfficeAgents.app/Contents/MacOS/OfficeAgents 2>/dev/null
git add -A
git commit -m "API Flow flow_gerar e Biblioteca de APIs"
git push origin main
git rev-parse --short HEAD
echo FLOW_API_DONE
