#!/bin/zsh
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
exec > >(tee -a sync-build.log) 2>&1
echo "SYNC_START $(date)"
gh auth status || { echo "GH_NOT_LOGGED_IN"; exit 2; }
cat > .gitignore <<'EOF'
build/
DerivedData/
*.zip
*.log
keys.json
.env
.DS_Store
xcuserdata/
*.xcuserstate
EOF
[ -d .git ] || git init -b main
git remote get-url origin >/dev/null 2>&1 || git remote add origin https://github.com/corevostartup/officeagents.git
git add -A
git -c user.name="Cássio" -c user.email="cassionunes.si@gmail.com" commit -m "OfficeAgents: atualizações GitHub, launcher e indicador" || echo "NOTHING_TO_COMMIT"
git branch -M main
git push -u origin main && echo "PUSH_OK $(git rev-parse --short HEAD) main"
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
echo "SYNC_DONE $(date)"
