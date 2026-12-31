#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
zsh build-officeagents.sh > oa-item19-build.out 2>&1
echo "OA_BUILD_EXIT=$?" >> oa-item19-build.out
tail -5 officeagents-build.log >> oa-item19-build.out 2>/dev/null
git add OfficeAgents/Views/OfficeView.swift relay >> oa-item19-build.out 2>&1
git commit -m "Item 19: Empresa Remota relay Cloudflare, pareamento, espelho ao vivo" >> oa-item19-build.out 2>&1
git push >> oa-item19-build.out 2>&1
echo "OA_HEAD=$(git log --oneline -1)" >> oa-item19-build.out
echo "OA_DONE19" >> oa-item19-build.out
