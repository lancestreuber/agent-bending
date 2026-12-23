import AppKit
import SwiftUI
import CoreFoundation

@MainActor private enum AppRuntime {
    static let model = AppModel()
}

@MainActor private final class StudioWindow: NSObject, NSWindowDelegate {
    static let shared = StudioWindow()
    private var controller: NSWindowController?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(applicationFocusChanged(_:)), name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationFocusChanged(_:)), name: NSApplication.didResignActiveNotification, object: nil)
    }

    @objc private func applicationFocusChanged(_ notification: Notification) { syncFocus() }

    private func syncFocus() {
        let window = controller?.window
        AppRuntime.model.setStudioFocused(NSApplication.shared.isActive && window?.isVisible == true && window?.isMiniaturized == false)
    }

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

    func close() {
        controller?.close()
    }

    func windowWillClose(_ notification: Notification) {
        AppRuntime.model.studioDidClose()
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        controller?.window?.level = .normal
        syncFocus()
    }

    func windowDidMiniaturize(_ notification: Notification) { syncFocus() }
    func windowDidDeminiaturize(_ notification: Notification) { syncFocus() }
}

@main struct AgentBendingApp: App {
    @ObservedObject private var model = AppRuntime.model

    init() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async { AppRuntime.model.toggleTracking(source: "hotkey") }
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
        if CommandLine.arguments.contains("--start") || AppRuntime.model.settings.trackingOnLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { AppRuntime.model.start(source: "launch") }
        }
    }

    var body: some Scene {
        MenuBarExtra("Agent Bending", systemImage: model.tracking && !model.studioFocused ? (model.armed ? "hand.raised.fill" : "hand.raised") : "hand.raised.slash") {
            Button(model.tracking ? "Stop tracking" : "Start tracking") { model.toggleTracking(source: "menu") }
            Button(model.armed ? "Disarm gestures" : "Arm gestures") { model.toggleArmed() }
                .disabled(!model.tracking || model.studioFocused)
            Toggle("Practice mode", isOn: Binding(
                get: { model.settings.practiceMode },
                set: { model.setPracticeMode($0) }
            ))
            Divider()
            Text(model.studioFocused ? "Gesture Studio active: actions paused" : model.status)
            if model.studioOpen {
                Button("Close Gesture Studio") { StudioWindow.shared.close() }
            }
            StudioMenuButton()
            Divider()
            Button("Quit Agent Bending") {
                model.stop(source: "quit")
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
    @State private var previewExpanded = false
    @State private var actionDescription = ""
    @State private var actionFeedback = ""
    private var selectedIndex: Int? { model.settings.gestures.firstIndex { $0.id == selection } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Gestures").font(.title2.bold())
                List {
                    ForEach(model.settings.gestures) { gesture in
                        Button {
                            selection = gesture.id
                            actionDescription = ""
                            actionFeedback = ""
                        } label: {
                            HStack(spacing: 9) {
                                Circle()
                                    .fill(indicatorColor(model.gestureIndicators[gesture.id] ?? .red))
                                    .frame(width: 12, height: 12)
                                    .accessibilityLabel(indicatorLabel(model.gestureIndicators[gesture.id] ?? .red))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(gesture.name)
                                    Text(gesture.examples.isEmpty ? "Record an example to light up" : "\(gesture.action.rawValue) · \(GestureMatcher.compatibleExampleCount(gesture)) usable examples")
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
                if !model.tracking {
                    Text("Tracking is off. Gestures will not run in other apps.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(model.tracking ? "Stop tracking" : "Start tracking") { model.toggleTracking(source: "studio") }
                    .buttonStyle(.borderedProminent)
                    .help("Tracking uses the camera and runs gesture actions outside Studio.")
            }
            .frame(width: 230)
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let index = selectedIndex {
                        HStack(spacing: 12) {
                            TextField("Gesture name", text: gestureBinding(index, \.name))
                                .font(.title2.bold())
                            Text("\(GestureMatcher.compatibleExampleCount(model.settings.gestures[index])) usable examples")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Select a gesture or add one.").font(.title3)
                    }
                ZStack {
                    Color.black
                    if model.tracking {
                        CameraPreview(session: model.previewSession)
                        SkeletonOverlay(skeletons: model.skeletons, imageSize: model.cameraImageSize)
                    } else {
                        Text("Start the camera to see your hands here.")
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(height: previewExpanded ? 430 : 250)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    if model.tracking && (model.trainingID == selection || model.recordingResult?.gestureID == selection) {
                        RecordingOverlay(
                            countdown: model.trainingCountdown,
                            recording: model.recording,
                            progress: model.recordingProgress,
                            result: model.recordingResult
                        )
                        .frame(width: previewExpanded ? 190 : 160)
                        .padding(10)
                        .allowsHitTesting(false)
                    }
                }
                HStack {
                    Text("FaceTime camera · \(model.skeletons.count) hands visible")
                    Spacer()
                    if let index = selectedIndex {
                        Button {
                            model.train(model.settings.gestures[index].id)
                        } label: {
                            Label(model.trainingID == selection ? (model.recording ? "Recording…" : "Get ready…") : "Record example", systemImage: "record.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(!model.tracking || model.trainingID != nil)
                    }
                    Button(previewExpanded ? "Smaller view" : "Larger view") { previewExpanded.toggle() }
                }
                    if let index = selectedIndex {
                        Divider()
                        Text("Action").font(.title3.bold())
                        actionEditor(index)
                        Divider()
                        Text("Gesture settings").font(.title3.bold())
                        trainingEditor(index)
                    } else {
                        Text("Record at least five examples, then describe what the gesture should do.")
                            .foregroundStyle(.secondary)
                    }
                    DisclosureGroup("Tracking settings") {
                        Toggle("Arm automatically when tracking starts", isOn: Binding(
                            get: { model.settings.autoArmOnStart },
                            set: { model.setAutoArm($0) }
                        ))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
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

    @ViewBuilder private func actionEditor(_ index: Int) -> some View {
        let id = model.settings.gestures[index].id
        let action = model.settings.gestures[index].action
        Text("Currently: \(action.rawValue)\(model.settings.gestures[index].argument.isEmpty ? "" : " · \(model.settings.gestures[index].argument)")")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Text("Run in")
            TextField("Any app (leave blank)", text: gestureBinding(index, \.appFilter))
                .textFieldStyle(.roundedBorder)
        }
        if !model.settings.gestures[index].appFilter.isEmpty {
            Text("This gesture runs only while \(model.settings.gestures[index].appFilter) is the active app. Studio shows handshape matches even when this rule would block the action.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if action == .runScript {
            HStack {
                Button(model.scriptTestBusy ? "Running…" : "Run saved script once") { model.testScript(for: id) }
                    .disabled(model.scriptTestBusy)
                Text("Runs the real workflow, including any messages or other effects.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.scriptTestGestureID == id && !model.scriptTestResult.isEmpty {
                Text(model.scriptTestResult).font(.caption).textSelection(.enabled)
                Text("This result is shared with Codex if you send feedback.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        TextField("For example: type 👍 where I’m writing", text: $actionDescription)
            .textFieldStyle(.roundedBorder)
            .onSubmit { model.planAction(actionDescription, for: id, forceScript: true) }
        HStack {
            Button(model.codexBusy ? "Codex is working…" : "Build custom workflow with Codex") {
                model.planAction(actionDescription, for: id, forceScript: true)
            }
            .buttonStyle(.borderedProminent)
            .disabled(actionDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.codexBusy)
            Text("Uses your local Codex CLI sign-in")
                .font(.caption).foregroundStyle(.secondary)
        }
        if model.codexTargetID == id && (model.codexBusy || !model.codexMessage.isEmpty) {
            Text(model.codexMessage).font(.caption).foregroundStyle(.secondary)
        }
        if model.codexProposalID == id, let proposal = model.codexProposal {
            VStack(alignment: .leading, spacing: 6) {
                if proposal.action == "question" {
                    Text("Codex needs one detail").font(.headline)
                    Text(proposal.question)
                } else {
                    Text("Proposed workflow").font(.headline)
                    Text(proposal.summary)
                    if proposal.action == "script" {
                        Text("Syntax checked, but not run. After assigning it, use Run script once to test the result.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("How it works").font(.subheadline.bold())
                        ForEach(proposal.steps.indices, id: \.self) { step in
                            Text("\(step + 1). \(proposal.steps[step])")
                        }
                        Text("What it uses").font(.subheadline.bold())
                        Text(proposal.access)
                        Text("What it changes").font(.subheadline.bold())
                        Text(proposal.changes)
                        DisclosureGroup("Technical details: show script") {
                            ScrollView {
                                Text(proposal.script)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 220)
                        }
                    } else {
                        Text("\(proposal.resolvedAction?.rawValue ?? "Action")\(proposal.argument.isEmpty ? "" : ": \(proposal.argument)")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("This workflow will run with your Mac user permissions after you assign it.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Use this action") { model.applyCodexProposal(to: id) }
                        .buttonStyle(.borderedProminent)
                }
                TextField("What should Codex change or clarify?", text: $actionFeedback)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { sendActionFeedback(id) }
                Button("Send feedback to Codex") { sendActionFeedback(id) }
                    .disabled(actionFeedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.codexBusy)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        }
        HStack {
            Menu("Or choose from the list…") {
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
        Text("Codex writes a new local script for your description. Review it before assigning it. The command list works offline.")
            .font(.caption).foregroundStyle(.secondary)
        if action == .typeText || action == .openApp || action == .shortcut {
            TextField(action == .typeText ? "Text to type" : action == .openApp ? "App name" : "Shortcut, e.g. cmd+shift+right", text: gestureBinding(index, \.argument))
                .textFieldStyle(.roundedBorder)
        }
        if action == .runScript {
            DisclosureGroup("Saved script file") {
                Text(ScriptAction.url(for: id).path)
                    .font(.caption2)
                    .textSelection(.enabled)
            }
        }
        DisclosureGroup("Advanced action fields") {
            Picker("Action type", selection: gestureBinding(index, \.action)) {
                ForEach(GestureAction.allCases) { option in Text(option.rawValue).tag(option) }
            }
            if action == .browser || action == .herdr {
                TextField("Command identifier", text: gestureBinding(index, \.argument))
            }
            if action == .wisprCancel {
                TextField("Wispr cancel shortcut", text: settingBinding(\.wisprCancelShortcut))
            }
        }
    }

    @ViewBuilder private func trainingEditor(_ index: Int) -> some View {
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
        if GestureMatcher.isDynamic(model.settings.gestures[index]) {
            HStack {
                Text("Speed flexibility")
                Slider(value: gestureBinding(index, \.speedFlexibility), in: 0...1, step: 0.05)
                Text(model.settings.gestures[index].speedFlexibility.formatted(.number.precision(.fractionLength(2))))
                    .monospacedDigit().frame(width: 38)
            }
            Text("Higher allows the same movement at different speeds. Match tolerance above controls how closely the hand path must match your recordings.")
                .font(.caption).foregroundStyle(.secondary)
        }
        DisclosureGroup("Hand requirements") {
            Picker("Primary hand", selection: gestureBinding(index, \.primaryHand)) {
                ForEach(GestureHand.allCases) { hand in Text(hand.rawValue).tag(hand) }
            }
            Toggle("Require other hand visible", isOn: twoHandBinding(index))
            Toggle("Require other hand to be a fist", isOn: leftFistBinding(index))
            Text("Only the primary hand is scored. The other hand can act as a trigger. If you change the primary hand, you may need new examples.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if model.settings.gestures[index].examples.count > 0 {
            Button("Clear examples") {
                model.settings.gestures[index].examples.removeAll()
                model.settings.gestures[index].exampleHands.removeAll()
                model.save()
            }
        }
    }

    private func sendActionFeedback(_ id: UUID) {
        let feedback = actionFeedback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feedback.isEmpty else { return }
        model.planAction(actionDescription, for: id, feedback: feedback, forceScript: true)
        actionFeedback = ""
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
        VStack(spacing: 8) {
            if countdown > 0 {
                Text("GET READY")
                    .font(.caption.bold())
                Text("\(countdown)")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .contentTransition(.numericText())
            } else if recording {
                Text("● RECORDING")
                    .font(.caption.bold())
                    .foregroundStyle(.red)
                Text("Do the gesture now")
                    .font(.caption)
                ProgressView(value: progress)
                    .tint(.red)
            } else if let result {
                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "arrow.clockwise.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(result.succeeded ? .green : .orange)
                Text(result.succeeded ? "EXAMPLE SAVED" : "TRY AGAIN")
                    .font(.caption.bold())
                Text(result.message)
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}
