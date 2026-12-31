#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
echo "START $(date '+%Y-%m-%d %H:%M:%S')"
grep -c "showingAPIInfo" OfficeAgents/Views/OfficeView.swift
zsh build-officeagents.sh; echo "OA_BUILD_EXIT=$?"
ls -l build/Release/OfficeAgents.app/Contents/MacOS/OfficeAgents "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
git add OfficeAgents/Views/OfficeView.swift
git commit -m "Botao info em cada API no editor com processo de uso" || echo "COMMIT_RC=$?"
git push origin main; echo "PUSH_RC=$?"
git log -1 --oneline
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
} > oa-api-info.log 2>&1
cat oa-api-info.log
