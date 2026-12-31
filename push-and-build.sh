#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > >(tee -a sync-build.log) 2>&1
echo "PUSH_START $(date)"
gh auth switch -u corevostartup
git add -A
git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "Corrige ViewBuilder do painel de notificações" || echo NOTHING_TO_COMMIT
git push -u origin main && echo "PUSH_OK $(git rev-parse --short HEAD) main"
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
echo "PUSH_DONE $(date)"
