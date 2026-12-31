#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
echo "FLOWABA_START $(date)"
grep -c "esquece a API Flow" OfficeAgents/Engine/OfficeStore.swift
grep -c "Sem contingência: a falha é autorização" OfficeAgents/Engine/OfficeStore.swift
git add OfficeAgents/Engine/OfficeStore.swift
git commit -m "Flow: padrao aba do navegador autorizada, API so explicita" || true
git push
echo "FLOWABA_HEAD $(git rev-parse --short HEAD)"
echo "FLOWABA_DONE"
} > oa-flow-aba-commit.out 2>&1
cat oa-flow-aba-commit.out
