#!/usr/bin/env python3
"""Inspect or change a saved Agent Bending gesture binding without opening Studio."""

import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path

SETTINGS = Path.home() / "Library/Application Support/AgentBending/settings.json"
ACTIONS = {
    "arm": "Arm / disarm",
    "wispr-start": "Wispr: start",
    "wispr-finish": "Wispr: finish",
    "wispr-cancel": "Wispr: cancel",
    "app": "Open app",
    "shortcut": "Keyboard shortcut",
    "text": "Type text",
    "browser": "Browser command",
    "herdr": "Herdr command",
}
COMMANDS = {
    "browser": {"nextTab", "previousTab", "newTab", "back", "forward", "reload"},
    "herdr": {"nextTab", "previousTab", "nextPane", "previousPane", "workspaces"},
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", help="List saved gestures and bindings")
    parser.add_argument("--gesture", help="Gesture name or UUID")
    parser.add_argument("--action", choices=ACTIONS)
    parser.add_argument("--argument", default="", help="App, shortcut, or command identifier")
    parser.add_argument("--app-filter", help="Optional exact frontmost app name")
    args = parser.parse_args()
    if not SETTINGS.exists():
        parser.error("No settings yet. Open Agent Bending once first.")
    settings = json.loads(SETTINGS.read_text())
    gestures = settings["gestures"]
    if args.list:
        for gesture in gestures:
            print(f"{gesture['id']}  {gesture['name']}  →  {gesture['action']} {gesture.get('argument', '')}")
        return
    if not args.gesture or not args.action:
        parser.error("--gesture and --action are required to change a binding")
    matches = [g for g in gestures if g["id"] == args.gesture or g["name"] == args.gesture]
    if len(matches) != 1:
        parser.error(f"Expected exactly one gesture; found {len(matches)}")
    if args.action in COMMANDS and args.argument not in COMMANDS[args.action]:
        parser.error(f"{args.action} command must be one of: {', '.join(sorted(COMMANDS[args.action]))}")
    if args.action in {"app", "shortcut", "text"} and not args.argument:
        parser.error("This action needs --argument")
    gesture = matches[0]
    gesture["action"] = ACTIONS[args.action]
    gesture["argument"] = args.argument
    if args.app_filter is not None:
        gesture["appFilter"] = args.app_filter
    handle, temporary = tempfile.mkstemp(prefix="settings-", suffix=".json", dir=SETTINGS.parent)
    try:
        with os.fdopen(handle, "w") as output:
            json.dump(settings, output, indent=2)
            output.write("\n")
        os.replace(temporary, SETTINGS)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    subprocess.run(["notifyutil", "-p", "dev.agentbending.reload"], check=True)
    print(f"Bound {gesture['name']} → {gesture['action']} {gesture['argument']}")


if __name__ == "__main__":
    main()
