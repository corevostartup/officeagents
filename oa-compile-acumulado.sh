#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > oa-compile-acumulado.out 2>&1
echo "START $(date)"
echo "HEAD_BEFORE $(git rev-parse --short HEAD)"
git status --short
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
tail -8 officeagents-build.log
ls -l "/Users/cassio/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
if [ -n "$(git status --porcelain -- OfficeAgents)" ]; then git add OfficeAgents && git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "Leva acumulada GGUF vinculo e Obsidian" || echo COMMIT_FAILED; fi
git push origin main && echo "PUSH_OK $(git rev-parse --short HEAD)"
echo "DONE $(date)"
