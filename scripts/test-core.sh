#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc Sources/AgentBending/GestureCore.swift Sources/AgentBending/ASLTCoach.swift scripts/test-core.swift -o .build/test-core
.build/test-core
