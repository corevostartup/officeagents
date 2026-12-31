#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > oa-obsidian-editor-build.out 2>&1
echo "START $(date)"
grep -c "isObsidianBrain" OfficeAgents/Views/OfficeView.swift
grep -c "Saúde do cofre" OfficeAgents/Views/OfficeView.swift
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
tail -5 officeagents-build.log
ls -l "/Users/cassio/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
git add OfficeAgents/Views/OfficeView.swift
git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "API Obsidian: editor limpo, so diretorio do cofre e saude" || echo NOTHING_TO_COMMIT
git push origin main && echo "PUSH_OK $(git rev-parse --short HEAD)"
echo "DONE $(date)"
