#!/bin/zsh
# Uso: zsh make-release.sh v1.2.3 dono/repositorio
# Compila Release, zipa OfficeAgents.app e publica Release no GitHub privado (gh autenticado).
set -e
TAG="${1:?informe a tag, ex v1.2.3}"; REPO="${2:?informe dono/repositorio}"
cd "$(dirname "$0")"
zsh build-officeagents.sh
ditto -c -k --keepParent "$HOME/Desktop/OfficeAgents.app" OfficeAgents.zip
gh release create "$TAG" OfficeAgents.zip --repo "$REPO" --title "OfficeAgents $TAG" --notes "Release $TAG"
echo "RELEASE_OK $TAG $REPO"
