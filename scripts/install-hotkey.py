#!/usr/bin/env python3
"""Add Hyper+J to the selected Karabiner profile without changing other rules."""
import json
import os
from pathlib import Path
from shutil import copy2
from tempfile import NamedTemporaryFile

root = Path(__file__).resolve().parent.parent
config = Path.home() / ".config/karabiner/karabiner.json"
backup = config.with_name("karabiner.json.pre-agent-bending")
data = json.loads(config.read_text())
profile = next((item for item in data["profiles"] if item.get("selected")), None)
if profile is None:
    raise SystemExit("No selected Karabiner profile")

rules = profile.setdefault("complex_modifications", {}).setdefault("rules", [])
description = "Agent Bending: Hyper+J toggles gesture tracking"
rule = {
    "description": description,
    "manipulators": [{
        "type": "basic",
        "from": {
            "key_code": "j",
            "modifiers": {
                "mandatory": ["left_command", "left_control", "left_option", "left_shift"]
            },
        },
        "to": [{"shell_command": f"/bin/bash '{root / 'scripts/toggle.sh'}'"}],
    }],
}
existing = next((index for index, item in enumerate(rules) if item.get("description") == description), None)
if existing is None:
    rules.append(rule)
else:
    rules[existing] = rule

if not backup.exists():
    copy2(config, backup)
with NamedTemporaryFile("w", dir=config.parent, prefix="karabiner.", suffix=".json", delete=False) as temp:
    json.dump(data, temp, indent=2)
    temp.write("\n")
    temporary = Path(temp.name)
os.chmod(temporary, config.stat().st_mode & 0o777)
temporary.replace(config)
print("Installed Hyper+J toggle in the selected Karabiner profile")
