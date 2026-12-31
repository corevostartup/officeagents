#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
echo "== status =="; git status --porcelain
git add OfficeAgents/Models/Agent.swift OfficeAgents/Engine/OfficeStore.swift OfficeAgents/Views/OfficeView.swift
git commit -m "Nome do fluxo opcional, automatico pelas etapas quando em branco" || echo "commit: nada novo ou falhou"
git push origin main && echo "PUSH_OK" || echo "PUSH_FALHOU"
git log --oneline -1
grep -c "automaticName" OfficeAgents/Models/Agent.swift OfficeAgents/Views/OfficeView.swift
echo "DONE_SEM_COMPILAR"
} > oa-fluxo-nome.out 2>&1
cat oa-fluxo-nome.out
