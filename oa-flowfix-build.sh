#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > oa-flowfix-build.out 2>&1
echo "START $(date)"
grep -c creditApproval OfficeAgents/Engine/OfficeStore.swift
gh auth switch -u corevostartup
git add -A
git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "Flow aba: creditos confirma geracao, download vira evidencia e nome 0001" || echo NOTHING_TO_COMMIT
git push -u origin main && echo "PUSH_OK $(git rev-parse --short HEAD)"
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
stat -f "%z %Sm" /Users/cassio/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents
echo "DONE $(date)"
