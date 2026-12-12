#!/bin/bash
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)/build/AgentBending.app"
if /usr/bin/pgrep -x AgentBending >/dev/null; then
  /usr/bin/notifyutil -p dev.agentbending.toggle
else
  if ! /usr/bin/open -g -a "$app" --args --start; then
    /bin/sleep 0.5
    /usr/bin/open -g -a "$app" --args --start
  fi
fi
