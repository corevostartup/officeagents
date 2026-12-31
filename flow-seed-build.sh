cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
zsh build-officeagents.sh
echo OA_BUILD_EXIT=$?
git add -A
git commit -m "Flow API ja adicionada vinculada a todos"
git push
git rev-parse --short HEAD
stat -f "%z %Sm" "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
stat -f "%z %Sm" "build/Release/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo OA_DONE_FLOWSEED
