#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
echo "START $(date '+%Y-%m-%d %H:%M:%S')"
grep -n "maxHeight: .infinity" OfficeAgents/Views/OfficeView.swift | head -5
zsh build-officeagents.sh; echo "OA_BUILD_EXIT=$?"
ls -l build/Release/OfficeAgents.app/Contents/MacOS/OfficeAgents "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents" 2>/dev/null || find build -name OfficeAgents -type f -maxdepth 6 -exec ls -l {} \;
git add OfficeAgents/Views/OfficeView.swift
git commit -m "Tela de APIs preenche altura ate embaixo" || echo "COMMIT_RC=$?"
git push origin main; echo "PUSH_RC=$?"
git log -1 --oneline
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
} > oa-apis-altura.log 2>&1
cat oa-apis-altura.log
