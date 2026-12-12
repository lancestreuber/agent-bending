import AppKit
import SwiftUI
import CoreFoundation

@MainActor private enum AppRuntime {
    static let model = AppModel()
}

@MainActor private final class StudioWindow: NSObject, NSWindowDelegate {
    static let shared = StudioWindow()
    private var controller: NSWindowController?

    func show() {
        AppRuntime.model.studioDidOpen()
        if controller == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 780),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Gesture Studio"
            window.identifier = NSUserInterfaceItemIdentifier("AgentBendingGestureStudio")
            window.minSize = NSSize(width: 900, height: 620)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: StudioView(model: AppRuntime.model))
            window.center()
            controller = NSWindowController(window: window)
        }
        controller?.window?.level = .floating
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
        controller?.showWindow(nil)
        controller?.window?.makeKeyAndOrderFront(nil)
        controller?.window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        AppRuntime.model.studioDidClose()
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        controller?.window?.level = .normal
    }
}

@main struct AgentBendingApp: App {
    @ObservedObject private var model = AppRuntime.model

    init() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async { AppRuntime.model.toggleTracking() }
            }, "dev.agentbending.toggle" as CFString, nil, .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async { StudioWindow.shared.show() }
            }, "dev.agentbending.studio" as CFString, nil, .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async { AppRuntime.model.reloadSettings() }
            }, "dev.agentbending.reload" as CFString, nil, .deliverImmediately
        )
        if CommandLine.arguments.contains("--start") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { AppRuntime.model.start() }
        }
    }

    var body: some Scene {
        MenuBarExtra("Agent Bending", systemImage: model.tracking ? (model.armed ? "hand.raised.fill" : "hand.raised") : "hand.raised.slash") {
            Button(model.tracking ? "Stop tracking" : "Start tracking") { model.toggleTracking() }
            Button(model.armed ? "Disarm gestures" : "Arm gestures") { model.toggleArmed() }
                .disabled(!model.tracking || model.studioOpen)
            Toggle("Practice mode", isOn: Binding(
                get: { model.settings.practiceMode },
                set: { model.setPracticeMode($0) }
            ))
            Divider()
            Text(model.status)
            StudioMenuButton()
            Divider()
            Button("Quit Agent Bending") {
                model.stop()
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

private struct StudioMenuButton: View {
    var body: some View {
        Button("Open Gesture Studio…") { StudioWindow.shared.show() }
    }
}

private struct StudioView: View {
    @ObservedObject var model: AppModel
    @State private var selection: UUID?
    @State private var previewExpanded = true

    private var selectedIndex: Int? { model.settings.gestures.firstIndex { $0.id == selection } }
    private var aslTFeedback: ASLTFeedback {
        ASLTCoach.evaluate(model.skeletons.first(where: { $0.handedness == "Right" }) ?? model.skeletons.first)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Gestures").font(.title2.bold())
                Text(model.tracking ? "Studio practice · commands paused" : "Camera stopped")
                    .foregroundStyle(.secondary)
                List {
                    ForEach(model.settings.gestures) { gesture in
                        Button {
                            selection = gesture.id
                        } label: {
                            HStack(spacing: 9) {
                                Circle()
                                    .fill(indicatorColor(model.gestureIndicators[gesture.id] ?? .red))
                                    .frame(width: 12, height: 12)
                                    .accessibilityLabel(indicatorLabel(model.gestureIndicators[gesture.id] ?? .red))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(gesture.name)
                                    Text(gesture.examples.isEmpty ? "Record an example to light up" : "\(gesture.action.rawValue) · \(gesture.examples.count) examples")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                            .background(selection == gesture.id ? Color.accentColor.opacity(0.18) : Color.clear)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 8) {
                    legendItem("No", color: .red)
                    legendItem("Close", color: .yellow)
                    legendItem("Match", color: .green)
                }
                .font(.caption2)
                Text("Lights compare after your first saved example. Five examples are needed before a gesture can run. Studio always pauses commands.")
                    .font(.caption2).foregroundStyle(.secondary)
                HStack {
                    Button("Add") {
                        model.addGesture()
                        selection = model.settings.gestures.last?.id
                    }
                    Button("Remove") {
                        if let selection { model.removeGesture(selection); self.selection = nil }
                    }.disabled(selection == nil)
                }
                Spacer()
                Button(model.tracking ? "Stop camera" : "Start camera") { model.toggleTracking() }
                    .buttonStyle(.borderedProminent)
                .accessibilityLabel(model.tracking ? "Stop camera" : "Start camera")
            }
            .frame(width: 230)
            .padding()
            Divider()
            VStack(spacing: 0) {
                ZStack {
                    Color.black
                    if model.tracking {
                        CameraPreview(session: model.previewSession)
                        SkeletonOverlay(skeletons: model.skeletons, imageSize: model.cameraImageSize)
                        if model.trainingID == selection || model.recordingResult?.gestureID == selection {
                            RecordingOverlay(
                                countdown: model.trainingCountdown,
                                recording: model.recording,
                                progress: model.recordingProgress,
                                result: model.recordingResult
                            )
                            .allowsHitTesting(false)
                        }
                    } else {
                        Text("Start the camera to see your hands here.")
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(height: previewExpanded ? 430 : 250)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding([.top, .horizontal], 16)
                HStack {
                    Text("MacBook FaceTime camera")
                    Spacer()
                    Button(previewExpanded ? "Smaller view" : "Wider view") { previewExpanded.toggle() }
                }
                .font(.caption)
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                HStack {
                    Text("Hand tracking: \(model.skeletons.count) visible")
                    Spacer()
                    Text("Cyan: right · Yellow: left")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                if let index = selectedIndex, model.settings.gestures[index].isASLTReference {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ASL T: \(aslTFeedback.summary)")
                        HStack {
                            Text(aslTFeedback.fingersCurled ? "✓ Fist" : "○ Curl fingers")
                            Text(aslTFeedback.thumbInGap ? "✓ Thumb in gap" : "○ Move thumb between index and middle")
                            Spacer()
                            Link("Reference", destination: URL(string: "https://deafchildren.org/wp-content/uploads/2019/06/ASL-Alphabet-ASDC.pdf")!)
                        }
                        .font(.caption)
                        Text("The camera shows a flat view, so this check cannot confirm thumb depth.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let index = selectedIndex {
                        editor(index)
                    } else {
                        Text("Select a gesture or add one.").font(.title3)
                        Text("Record at least five examples, then bind the gesture to a command. Eight to twelve varied recordings usually give the matcher a better range to compare.")
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                    Text("Wispr Flow shortcuts").font(.headline)
                    Text("Set the same hands-free shortcut in Wispr Flow and here. Start and Finish use the same toggle; Cancel has a separate shortcut. Example: fn+space.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("Hands-free toggle").frame(width: 150, alignment: .leading)
                        TextField("fn+space", text: settingBinding(\.wisprToggleShortcut))
                    }
                    HStack {
                        Text("Cancel").frame(width: 150, alignment: .leading)
                        TextField("escape", text: settingBinding(\.wisprCancelShortcut))
                    }
                    Divider()
                    Text("Status: \(model.status)").font(.caption).foregroundStyle(.secondary)
                    Text(model.handSeen ? "Hand visible" : "No hand visible")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Practice mode: show matches without running commands", isOn: Binding(
                        get: { model.settings.practiceMode },
                        set: { model.setPracticeMode($0) }
                    ))
                    Toggle("Arm automatically when tracking starts", isOn: Binding(
                        get: { model.settings.autoArmOnStart },
                        set: { model.setAutoArm($0) }
                    ))
                    Text("Studio always pauses commands. When you close it, tracking resumes armed if this setting is on.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func indicatorColor(_ indicator: GestureIndicator) -> Color {
        switch indicator {
        case .red: .red
        case .yellow: .yellow
        case .green: .green
        }
    }

    private func legendItem(_ title: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }

    private func indicatorLabel(_ indicator: GestureIndicator) -> String {
        switch indicator {
        case .red: "No match"
        case .yellow: "Close match"
        case .green: "Clear match"
        }
    }

    @ViewBuilder private func editor(_ index: Int) -> some View {
        let id = model.settings.gestures[index].id
        TextField("Gesture name", text: gestureBinding(index, \.name))
            .font(.title2.bold())
        HStack {
            Menu("Choose command…") {
                ForEach(["Agent Bending", "Wispr Flow", "Karabiner", "Browser", "Herdr", "Mac", "Custom"], id: \.self) { category in
                    Menu(category) {
                        ForEach(model.actionChoices.filter { $0.category == category }) { choice in
                            Button(choice.title) { model.apply(choice, to: id) }
                                .help(choice.detail)
                        }
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            Button("Refresh list") { model.refreshActions() }
            Spacer()
        }
        Text("Choose a ready-made command, then record examples. Karabiner commands come from your selected profile.")
            .font(.caption).foregroundStyle(.secondary)
        Picker("Action", selection: gestureBinding(index, \.action)) {
            ForEach(GestureAction.allCases) { action in Text(action.rawValue).tag(action) }
        }
        let action = model.settings.gestures[index].action
        if action == .openApp || action == .shortcut || action == .browser || action == .herdr {
            TextField(action == .openApp ? "App name, e.g. Discord" : action == .shortcut ? "Shortcut, e.g. cmd+shift+right" : "Command identifier", text: gestureBinding(index, \.argument))
        }
        TextField("Only in app (optional, exact app name)", text: gestureBinding(index, \.appFilter))
        Toggle("Require two hands", isOn: twoHandBinding(index))
        Toggle("Require left fist throughout", isOn: leftFistBinding(index))
        Toggle("Check against the ASL T handshape", isOn: gestureBinding(index, \.isASLTReference))
        Picker("Gesture motion", selection: gestureBinding(index, \.motion)) {
            ForEach(GestureMotion.allCases) { motion in Text(motion.rawValue).tag(motion) }
        }
        Text("Choose Hold for a handshape such as an open palm. Choose Movement for a swipe or an opening motion. Auto uses the strongest part of each recording.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Text("Recording window")
            Slider(value: gestureBinding(index, \.captureSeconds), in: 0.75...4.0, step: 0.25)
            Text("\(model.settings.gestures[index].captureSeconds.formatted(.number.precision(.fractionLength(2))))s")
                .monospacedDigit().frame(width: 48)
        }
        Text("This is the maximum for movements. Hold gestures capture a brief pose after the countdown. Movement examples discard quiet time before and after the motion.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Text("Match tolerance")
            Slider(value: gestureBinding(index, \.threshold), in: 0.08...0.45)
            Text(model.settings.gestures[index].threshold.formatted(.number.precision(.fractionLength(2))))
                .monospacedDigit().frame(width: 38)
        }
        Text("Lower tolerance reduces accidental matches. Train and test in the same camera position.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Button(model.recording && model.trainingID == id ? "Recording…" : "Record example") { model.train(id) }
                .buttonStyle(.borderedProminent)
                .disabled(!model.tracking || model.trainingID != nil)
                .accessibilityLabel("Record example")
            Text("\(model.settings.gestures[index].examples.count) recorded · 5 needed")
            if model.settings.gestures[index].examples.count > 0 {
                Button("Clear examples") {
                    model.settings.gestures[index].examples.removeAll()
                    model.save()
                }
            }
        }
        Text("Watch the camera view: 3, 2, 1, then perform the gesture while the red recording bar fills. A saved or retry message appears when recording ends. Keep both hands visible for a two-hand gesture. Actions run only while armed, except Arm / disarm.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func twoHandBinding(_ index: Int) -> Binding<Bool> {
        Binding(get: { model.settings.gestures[index].requiresTwoHands || model.settings.gestures[index].requiresLeftFist }, set: {
            model.settings.gestures[index].requiresTwoHands = $0
            if !$0 { model.settings.gestures[index].requiresLeftFist = false }
            model.save()
        })
    }

    private func leftFistBinding(_ index: Int) -> Binding<Bool> {
        Binding(get: { model.settings.gestures[index].requiresLeftFist }, set: {
            model.settings.gestures[index].requiresLeftFist = $0
            if $0 { model.settings.gestures[index].requiresTwoHands = true }
            model.save()
        })
    }

    private func gestureBinding<Value>(_ index: Int, _ path: WritableKeyPath<GestureTemplate, Value>) -> Binding<Value> {
        Binding(get: { model.settings.gestures[index][keyPath: path] }, set: {
            model.settings.gestures[index][keyPath: path] = $0
            model.save()
        })
    }

    private func settingBinding<Value>(_ path: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: path] }, set: {
            model.settings[keyPath: path] = $0
            model.save()
        })
    }
}

private struct RecordingOverlay: View {
    let countdown: Int
    let recording: Bool
    let progress: Double
    let result: RecordingResult?

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 10) {
                if countdown > 0 {
                    Text("GET READY")
                        .font(.headline)
                    Text("\(countdown)")
                        .font(.system(size: 96, weight: .heavy, design: .rounded))
                        .contentTransition(.numericText())
                    Text("Start when the countdown ends")
                        .font(.callout)
                } else if recording {
                    Text("●  RECORDING — DO THE GESTURE NOW")
                        .font(.headline)
                        .foregroundStyle(.red)
                    ProgressView(value: progress)
                        .tint(.red)
                        .frame(width: 260)
                    Text("Keep your hands in view until the bar is full")
                        .font(.callout)
                } else if let result {
                    Image(systemName: result.succeeded ? "checkmark.circle.fill" : "arrow.clockwise.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(result.succeeded ? .green : .orange)
                    Text(result.succeeded ? "EXAMPLE SAVED" : "TRY AGAIN")
                        .font(.headline)
                    Text(result.message)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.white)
            .padding(24)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18))
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
