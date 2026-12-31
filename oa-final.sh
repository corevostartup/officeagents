#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
rm -f token-build-push.sh token-build-push.log
wc -c OfficeAgents/Views/OfficeView.swift OfficeAgents/Engine/OfficeStore.swift
zsh build-officeagents.sh
echo OA_BUILD_EXIT=$?
tail -12 officeagents-build.log
ls -l "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
git add -A -- . ':(exclude)oa-final.sh' ':(exclude)oa-final.log'
git status --short
if git diff --cached --name-only | grep -Eiq 'keys\.json|\.env$|secret|cofre'; then
  echo OA_SECRET_BLOCKED; git diff --cached --name-only
else
  git commit -m "Um so icone launcher na barra superior"
  git push origin main; echo OA_PUSH_EXIT=$?
fi
git log -1 --oneline; git branch --show-current; echo OA_DONE
