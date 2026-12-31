#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
echo "FLOWFIX_START $(date)"
grep -c "decidedFlowRoute" OfficeAgents/Engine/OfficeStore.swift
grep -c "ROTA FLOW DESTA TAREFA" OfficeAgents/Engine/OfficeStore.swift
git add OfficeAgents/Engine/OfficeStore.swift
git commit -m "Flow: rota API decidida pelo app, no Flow nao e navegador" || true
git push
echo "FLOWFIX_HEAD $(git rev-parse --short HEAD)"
echo "FLOWFIX_DONE"
} > oa-flowfix-commit.out 2>&1
cat oa-flowfix-commit.out
