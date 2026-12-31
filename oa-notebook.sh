cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
grep -q "groupedAgentFolders" OfficeAgents/Views/OfficeView.swift && echo GREP_OK
zsh build-officeagents.sh; echo OA_BUILD_EXIT=$?
git add OfficeAgents/Views/OfficeView.swift
git commit -m "Notebook Diretor: agentes sem Sem projeto, raiz agentes e projetos" || true
git push origin main; echo OA_HEAD=$(git rev-parse --short HEAD)
ls -l "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents"
echo OA_DONE
