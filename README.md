# Agent Bending

Control your Mac with hand gestures from its built-in camera. Agent Bending lives in the menu bar. You record your own gestures, see what the camera recognizes, and assign each gesture an app, keyboard shortcut, or built-in command. Recognition runs locally with Apple's Vision framework.

Build it on your Mac. There is no downloaded app or account to set up.

## What you need

- A MacBook running macOS 15 or newer, with its built-in camera
- Xcode Command Line Tools and Swift 6
- Camera permission for the app
- Accessibility permission if you want it to send keyboard shortcuts or type text
- Codex CLI and a `codex login` session if you want to describe custom actions in plain language

Wispr Flow, Karabiner-Elements, and Herdr are optional. You can use Agent Bending for ordinary app launches and shortcuts without any of them.

## Build and start

```bash
git clone https://github.com/lancestreuber/agent-bending.git
cd agent-bending
bash scripts/build-app.sh
open -a "$PWD/build/AgentBending.app"
```

The build script creates `build/AgentBending.app` and signs it locally. Without a code-signing identity, it uses an ad hoc signature; macOS may ask for Camera permission again after a rebuild. To use an identity already in your keychain, set `AGENT_BENDING_SIGNING_IDENTITY` before building. The script also recognizes an identity named `Agent Bending Local Development`.

Start tracking from the **Agent Bending** menu bar icon. The first start should prompt for Camera permission. For shortcuts, grant the built app access under **System Settings → Privacy & Security → Accessibility**. The app starts in **Practice mode**, so it shows matches without running commands. Turn Practice mode off when you want actions to run.

## Make your first gesture

1. Open **Gesture Studio** from the menu bar and start the camera. You should see your hand and its tracked joints in the preview.
2. Click **Add**, give the gesture a name, and choose **Hold**, **Movement**, or **Auto** under **Gesture settings**. Hold is for a handshape; Movement is for a swipe or other motion. Auto judges the recordings.
3. Click **Record example**. Wait for the 3–2–1 countdown, then perform the gesture while the recording bar is visible. The app confirms whether it saved the example.
4. Record at least five examples. Eight to twelve, with small natural variations, is a useful starting set. Use the red, yellow, and green lights in the list to practice. The lights begin comparing after the first example; an action needs five.
5. Below the camera, describe what the gesture should do and choose **Build custom workflow with Codex**, or pick a command from the list. Read what Codex says the workflow will do, use, and change, then choose **Use this action**. Turn off Practice mode, click into another app, and make a fresh gesture to try it. Tracking arms automatically by default. You can change that under **Tracking settings**.

Studio pauses gesture actions while it is the active app. Click into another app to use gestures; returning to Studio pauses them again. A pose still held when you switch apps stays blocked until you release it; other gestures remain available. Studio's **Stop tracking** button stops the camera and gesture actions everywhere. The menu bar **Practice mode** is a separate manual override. A held gesture fires once until you release it. Movement examples focus on the moving frames, and a match can fire as soon as the recorded path is traced, without waiting for a still pose afterward. The recording window can be adjusted per gesture. Under **Hand requirements**, choose the primary hand whose shape or movement defines the gesture. You can require the other hand to be visible or held in a fist; its shape does not affect the match score.

For a movement gesture, **Speed flexibility** controls how much its timing can differ from your recordings. **Match tolerance** controls how closely the hand path must match. Start with the defaults; raise Speed flexibility for the same movement performed at different speeds, or lower Match tolerance if unrelated motions trigger it.

## Commands you can assign

| Category | Examples | Notes |
| --- | --- | --- |
| Apps | Open Terminal or another installed app | An already-running app is activated. |
| Text | Type an emoji or short phrase at the focused text cursor | Requires Accessibility permission. |
| Shortcuts | `cmd+shift+t`, `ctrl+up` | Requires Accessibility permission. |
| Browser | Next tab, back, reload | Works when Brave, Chrome, or Safari is in front. |
| Wispr Flow | Start and finish hands-free dictation; cancel | Start and finish use Wispr's background URL commands. Cancel sends your configured shortcut. |
| Karabiner | App launches and simple key rules | The picker reads the selected local Karabiner profile; it does not run arbitrary shell commands from that profile. |
| Herdr | Tabs, panes, workspace picker | Requires a supported terminal window titled Herdr. |
| Custom script | A local Bash script for an action outside the built-in list | Review the script before assigning it; use **Run script once** to test and send feedback to Codex. |

The **Action** section sits directly under the camera. **Build custom workflow with Codex** uses your local Codex CLI to write a Bash script for that gesture. Studio checks Bash and embedded AppleScript syntax and asks Codex to repair a script that fails the check. Before you assign it, Studio explains the steps, the apps and permissions it uses, and any files or settings it changes. Syntax checks cannot tell whether an action will work in another app. After assigning it, use **Run script once** to test the result; Studio includes that result when you send feedback to Codex. The script is available under **Technical details** if you want to inspect it. The command list works without Codex. For manual bindings, expand **Advanced action fields**.

`scripts/bind-gesture.py --list` shows saved gestures. The script can update a binding and tell the running app to reload it; run `python3 scripts/bind-gesture.py --help` for its options.

If you use Karabiner's Hyper key, `python3 scripts/install-hotkey.py` adds **Hyper+J** to toggle tracking. It backs up the selected Karabiner configuration before changing it. This step is optional.

## Your data and permissions

Camera frames are processed on your Mac. The app saves gesture examples as hand landmarks in `~/Library/Application Support/AgentBending/settings.json`; it does not save camera video. Keep that file private if your gesture patterns are personal. Settings, recordings, and custom scripts stay outside this repository. Scripts are saved in `~/Library/Application Support/AgentBending/actions/`.

For debugging, Agent Bending writes daily event logs to `~/Library/Logs/AgentBending/`. They show tracking, focus changes, recognized gestures, blocked repeats, and action attempts. They do not contain camera frames, dictated speech, text inserted by a gesture, or custom script contents.

Agent Bending does not need a network connection for recognition or commands from the list. If you use **Build custom workflow with Codex**, your action description, feedback, and script test result are sent through your Codex CLI session. The app uses that existing login; it has no separate sign-in. Codex prepares a script but does not run it while planning. Camera access is needed for tracking; Accessibility access is needed to send simulated keys or text.

## Limits

- Camera capture currently uses the MacBook's built-in wide-angle camera. External cameras and iPhone Continuity Camera are not selectable.
- Gesture matching uses saved examples and simple distance thresholds. Train and practice in your normal lighting and camera position. Similar gestures can still be confused.
- Wispr Flow's hands-free URL commands are present in current Mac builds but are not part of its documented public API. A future Wispr update could change them. Herdr is controlled through keyboard shortcuts and requires the expected window title.

## Develop

```bash
bash scripts/test-core.sh
swift build -c release
```

The app is written in Swift and uses SwiftUI, AppKit, AVFoundation, and Vision. The matcher and gesture data types are in `Sources/AgentBending/GestureCore.swift`; camera tracking is in `CameraService.swift`; actions and saved settings are in `AppModel.swift`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for changes and testing. Agent Bending is licensed under the [MIT License](LICENSE).
