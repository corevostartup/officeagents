cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
zsh build-officeagents.sh > oa-ggufseed-build.out 2>&1
echo "OA_BUILD_EXIT=$?" >> oa-ggufseed-build.out
git add OfficeAgents/Engine/OfficeStore.swift
git commit -m "GGUF vinculada a todos e cartao vincular API e continuar" >> oa-ggufseed-build.out 2>&1
git push >> oa-ggufseed-build.out 2>&1
git log --oneline -1 >> oa-ggufseed-build.out 2>&1
ls -l "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents" >> oa-ggufseed-build.out 2>&1
echo DONE >> oa-ggufseed-build.out
