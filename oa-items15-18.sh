#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
zsh build-officeagents.sh > oa-items15-18-build.out 2>&1
echo "OA_BUILD_EXIT=$?" >> oa-items15-18-build.out
tail -5 officeagents-build.log >> oa-items15-18-build.out 2>/dev/null
git add -A >> oa-items15-18-build.out 2>&1
git commit -m "Itens 15-18: FFmpeg editar_video, VoiceStudio/GGUF biblioteca, Telegram CEO, contingencia anti-loop" >> oa-items15-18-build.out 2>&1
git push >> oa-items15-18-build.out 2>&1
echo "OA_HEAD=$(git log --oneline -1)" >> oa-items15-18-build.out
echo "OA_DONE15_18" >> oa-items15-18-build.out
