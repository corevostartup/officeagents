#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
OUT="$PWD/oa-audio-compile.out"
{
  echo "START $(date '+%Y-%m-%d %H:%M:%S')"
  echo "HEAD_BEFORE $(git log -1 --format='%h %s')"
  echo "STATUS_BEFORE"
  git status --porcelain -- OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
  zsh "$PWD/build-officeagents.sh"
  RC=$?
  echo "BUILD_RC=$RC"
  echo "BUILD_LOG_TAIL"
  tail -n 20 "$PWD/officeagents-build.log"
  if [ $RC -ne 0 ]; then
    echo "BUILD_FAILED_NO_COMMIT"
    exit $RC
  fi
  echo "DESKTOP_BINARY_STAT"
  stat -f '%z %Sm %N' -t '%Y-%m-%d %H:%M:%S' "/Users/cassio/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
  git add -- OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
  echo "STAGED_STAT"
  git diff --cached --stat
  git commit -m "Áudio: cada motor de narração na sua API, ativa é a principal, pedido pelo nome usa a específica sem fallback"
  echo "COMMIT_RC=$?"
  git push
  echo "PUSH_RC=$?"
  echo "HEAD_AFTER $(git log -1 --format='%H %h %s')"
  echo "STATUS_AFTER"
  git status --porcelain -- OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
  echo "DONE $(date '+%Y-%m-%d %H:%M:%S')"
} > "$OUT" 2>&1
RC=$?
cat "$OUT"
exit $RC
