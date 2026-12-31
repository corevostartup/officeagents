#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
OUT="$PWD/oa-cerebro-obsidian-build.out"
{
  echo "START $(date '+%Y-%m-%d %H:%M:%S')"
  echo "HEAD_BEFORE $(git log -1 --format='%h %s')"
  git status --porcelain -- OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
  zsh "$PWD/build-officeagents.sh"
  RC=$?
  echo "OA_BUILD_EXIT=$RC"
  tail -n 20 "$PWD/officeagents-build.log"
  if [ $RC -ne 0 ]; then echo "BUILD_FAILED_NO_COMMIT"; exit $RC; fi
  stat -f 'DESKTOP_BINARY %z %Sm %N' -t '%Y-%m-%d %H:%M:%S' "/Users/cassio/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
  git add -- OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
  git diff --cached --stat
  git commit -m "Cerebro abre Obsidian real direto no grafo, grafo interno so reserva declarada"
  echo "COMMIT_RC=$?"
  git push
  echo "PUSH_RC=$?"
  echo "HEAD_AFTER $(git log -1 --format='%H %h %s')"
  git status --porcelain -- OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
  echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
} > "$OUT" 2>&1
RC=$?
cat "$OUT"
exit $RC
