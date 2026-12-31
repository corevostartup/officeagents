#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
echo "START $(date '+%Y-%m-%d %H:%M:%S')"
grep -c "sem troca silenciosa" OfficeAgents/Engine/OfficeStore.swift
grep -c "substitutionNote" OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
zsh build-officeagents.sh; echo "OA_BUILD_EXIT=$?"
ls -l build/Release/OfficeAgents.app/Contents/MacOS/OfficeAgents "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
git add OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
git commit -m "Motor pedido obrigatorio sem fallback silencioso e selo de substituicao" || echo "COMMIT_RC=$?"
git push origin main; echo "PUSH_RC=$?"
git log -1 --oneline
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
} > oa-narracao-selo.log 2>&1
cat oa-narracao-selo.log
