#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > oa-cerebro-build.out 2>&1
echo "CEREBRO_START $(date)"
grep -c "memoria_buscar" OfficeAgents/Engine/OfficeStore.swift
grep -c "BrainGraphView" OfficeAgents/Views/OfficeView.swift
grep -c "obsidianBrain" OfficeAgents/Models/Agent.swift
git add -A
git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "Cerebro Obsidian: cofre unico, grafo integrado e memoria navegavel" || echo NOTHING_TO_COMMIT
git push -u origin main && echo "PUSH_OK $(git rev-parse --short HEAD) main"
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
ls -l "/Users/cassio/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo "CEREBRO_DONE $(date)"
