#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app="build/AgentBending.app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/AgentBending "$app/Contents/MacOS/AgentBending"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.agentbending.app</string>
<key>CFBundleName</key><string>Agent Bending</string>
<key>CFBundleExecutable</key><string>AgentBending</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSCameraUsageDescription</key><string>Agent Bending uses your camera to recognize hand gestures locally.</string>
<key>NSCameraUseContinuityCameraDeviceType</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app" >/dev/null
echo "$app"
