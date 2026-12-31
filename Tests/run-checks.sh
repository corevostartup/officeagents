#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
temporary="$(mktemp -d -t office-agents-checks)"
trap 'rm -rf "$temporary"' EXIT
swiftc -module-cache-path "$temporary/cache" -parse-as-library OfficeAgents/Models/Agent.swift OfficeAgents/Engine/AgentBrain.swift OfficeAgents/Engine/OfficeOrchestrator.swift Tests/SimulationChecks.swift -o "$temporary/checks"
"$temporary/checks"
