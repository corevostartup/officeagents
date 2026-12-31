cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
{
zsh build-officeagents.sh
echo OA_BUILD_EXIT=$?
git add -A
git commit -m "Rascunho de fluxo" || echo SEM_COMMIT
git push origin main
echo OA_HEAD=$(git rev-parse --short HEAD)
echo OA_REMOTE=$(git rev-parse --short origin/main)
stat -f "OA_DESKTOP_BIN=%z %Sm" -t "%Y-%m-%d %H:%M:%S" "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo OA_DONE
} 2>&1 | tee oa-draft.log
