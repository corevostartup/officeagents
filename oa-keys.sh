cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
grep -q "Pegar chave" OfficeAgents/Views/OfficeView.swift && grep -q "Padrão do sistema" OfficeAgents/Models/Agent.swift && echo GREP_OK
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
git add OfficeAgents/Views/OfficeView.swift OfficeAgents/Models/Agent.swift
git commit -m "APIs: Pegar chave oficial na Biblioteca e links oficiais" || true
git push origin main; echo OA_HEAD=$(git rev-parse --short HEAD)
ls -l "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo OA_DONE
