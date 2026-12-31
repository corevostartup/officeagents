#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > oa-acumulado-commit.out 2>&1
echo "START $(date) SEM BUILD por ordem do Diretor"
grep -c "isObsidianBrain" OfficeAgents/Views/OfficeView.swift
grep -c "instructionAsksAPI" OfficeAgents/Engine/OfficeStore.swift
grep -c "voiceStudioGGUFSeeded.v2" OfficeAgents/Engine/OfficeStore.swift
git add OfficeAgents/Views/OfficeView.swift OfficeAgents/Engine/OfficeStore.swift
git status --short
git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "Acumulado sem compilar: editor Obsidian limpo e GGUF vinculo/cartao por token" || echo NOTHING_TO_COMMIT
git push origin main && echo "PUSH_OK $(git rev-parse --short HEAD)"
echo "DONE $(date)"
