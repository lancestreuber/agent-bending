import AppKit
import SwiftUI
import CoreFoundation
import UniformTypeIdentifiers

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
    @State private var chatDrafts: [UUID: String] = [:]
    @State private var chatImages: [UUID: URL] = [:]
    @State private var gestureSearch = ""
    private var selectedIndex: Int? { model.settings.gestures.firstIndex { $0.id == selection } }
    private var displayedSkeletons: [HandSkeleton] {
        guard let selectedIndex else { return model.skeletons }
        let gesture = model.settings.gestures[selectedIndex]
        guard !gesture.requiresTwoHands && !gesture.requiresLeftFist else { return model.skeletons }
        return model.skeletons.filter { $0.handedness == gesture.primaryHand.rawValue }
    }
    private var visibleGestures: [GestureTemplate] {
        let query = gestureSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.settings.gestures }
        return model.settings.gestures.filter { gesture in
            gesture.name.localizedCaseInsensitiveContains(query) ||
            (model.codexConversations[gesture.id]?.messages.contains { $0.text.localizedCaseInsensitiveContains(query) } ?? false)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Gestures").font(.title2.bold())
                TextField("Search gestures and chats", text: $gestureSearch)
                    .textFieldStyle(.roundedBorder)
                List {
                    ForEach(visibleGestures) { gesture in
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
                                    Text(gesture.examples.isEmpty ? "Record an example to light up" : "\(gesture.action.rawValue) · \(GestureMatcher.compatibleExampleCount(gesture)) usable examples")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let count = model.codexConversations[gesture.id]?.messages.count, count > 0 {
                                        Text("\(count) chat messages").font(.caption2).foregroundStyle(.secondary)
                                    }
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
                        SkeletonOverlay(skeletons: displayedSkeletons, imageSize: model.cameraImageSize)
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
                    if let index = selectedIndex,
                       !model.settings.gestures[index].requiresTwoHands && !model.settings.gestures[index].requiresLeftFist {
                        Text("FaceTime camera · \(model.settings.gestures[index].primaryHand.rawValue) hand \(displayedSkeletons.isEmpty ? "not visible" : "tracked")")
                    } else {
                        Text("FaceTime camera · \(model.skeletons.count) hands visible")
                    }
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
        Text("Assigned: \(action.rawValue)\(model.settings.gestures[index].argument.isEmpty ? "" : " · \(model.settings.gestures[index].argument)")")
            .font(.subheadline).foregroundStyle(.secondary)
        if action == .runScript {
            Button(model.scriptTestBusy ? "Running…" : "Run saved script once") { model.testScript(for: id) }
                .disabled(model.scriptTestBusy)
            if let result = model.codexConversations[id]?.lastTestResult, !result.isEmpty {
                Text(result).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        Text("Chat with Codex").font(.headline)
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.codexConversations[id]?.messages ?? []) { message in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(message.role == "user" ? "You" : "Codex")
                                .font(.caption.bold()).foregroundStyle(message.role == "user" ? Color.accentColor : .secondary)
                            Text(message.text).textSelection(.enabled)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(message.role == "user" ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.09),
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                    if model.codexBusy && model.codexTargetID == id {
                        ProgressView(model.codexActivity.isEmpty ? "Codex is working…" : model.codexActivity).padding(8)
                    }
                    Color.clear.frame(height: 1).id("chat-bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.codexConversations[id]?.messages.count) { _, _ in scroll.scrollTo("chat-bottom", anchor: .bottom) }
            .onChange(of: selection) { _, _ in scroll.scrollTo("chat-bottom", anchor: .bottom) }
        }
        .frame(height: 240)
        .background(Color.secondary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        if model.codexTargetID == id && !model.codexMessage.isEmpty {
            Text(model.codexMessage).font(.caption).foregroundStyle(.orange)
        }
        if let proposal = model.codexConversations[id]?.proposal {
            VStack(alignment: .leading, spacing: 6) {
                Text("Proposed action").font(.headline)
                Text(proposal.summary)
                if proposal.action == "script" {
                    ForEach(proposal.steps.indices, id: \.self) { step in
                        Text("\(step + 1). \(proposal.steps[step])")
                    }
                    Text("Uses: \(proposal.access)").font(.caption).foregroundStyle(.secondary)
                    Text("Changes: \(proposal.changes)").font(.caption).foregroundStyle(.secondary)
                    Text("Syntax checked; behavior needs a test run.").font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("Show script") {
                        Text(proposal.script).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
                Button("Use this action") { model.applyCodexProposal(to: id) }
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        HStack(alignment: .bottom) {
            TextField("Ask Codex what this gesture should do, or reply here…", text: chatDraftBinding(id), axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .onSubmit { sendChat(id) }
            Button("Send") { sendChat(id) }
                .buttonStyle(.borderedProminent)
                .disabled((chatDrafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.codexBusy)
        }
        HStack {
            Button {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.png, .jpeg, .heic]
                panel.allowsMultipleSelection = false
                panel.begin { response in
                    if response == .OK, let url = panel.url { chatImages[id] = url }
                }
            } label: {
                Label("Attach screenshot", systemImage: "paperclip")
            }
            if let image = chatImages[id] {
                Text(image.lastPathComponent).font(.caption).lineLimit(1)
                Button("Remove", systemImage: "xmark.circle") { chatImages[id] = nil }
                    .labelStyle(.iconOnly)
            }
        }
        DisclosureGroup("Quick actions") {
            Menu("Choose action") {
                ForEach(["Agent Bending", "Wispr Flow", "Karabiner", "Browser", "Herdr", "Mac", "Custom"], id: \.self) { category in
                    Menu(category) {
                        ForEach(model.actionChoices.filter { $0.category == category }) { choice in
                            Button(choice.title) { model.apply(choice, to: id) }
                                .help(choice.detail)
                        }
                    }
                }
            }
            Button("Refresh list") { model.refreshActions() }
        }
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
            HStack {
                Text("Run in")
                TextField("Any app", text: gestureBinding(index, \.appFilter))
            }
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
        HStack {
            Text("Recording window")
            Slider(value: gestureBinding(index, \.captureSeconds), in: 0.75...4.0, step: 0.25)
            Text("\(model.settings.gestures[index].captureSeconds.formatted(.number.precision(.fractionLength(2))))s")
                .monospacedDigit().frame(width: 48)
        }
        HStack {
            Text("Match tolerance")
            Slider(value: gestureBinding(index, \.threshold), in: 0.08...0.45)
            Text(model.settings.gestures[index].threshold.formatted(.number.precision(.fractionLength(2))))
                .monospacedDigit().frame(width: 38)
        }
        if GestureMatcher.isDynamic(model.settings.gestures[index]) {
            HStack {
                Text("Speed flexibility")
                Slider(value: gestureBinding(index, \.speedFlexibility), in: 0...1, step: 0.05)
                Text(model.settings.gestures[index].speedFlexibility.formatted(.number.precision(.fractionLength(2))))
                    .monospacedDigit().frame(width: 38)
            }
        }
        DisclosureGroup("Hand requirements") {
            Picker("Primary hand", selection: gestureBinding(index, \.primaryHand)) {
                ForEach(GestureHand.allCases) { hand in Text(hand.rawValue).tag(hand) }
            }
            Toggle("Require other hand visible", isOn: twoHandBinding(index))
            Toggle("Require other hand to be a fist", isOn: leftFistBinding(index))
        }
        if model.settings.gestures[index].examples.count > 0 {
            Button("Clear examples") {
                model.settings.gestures[index].examples.removeAll()
                model.settings.gestures[index].exampleHands.removeAll()
                model.save()
            }
        }
    }

    private func chatDraftBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { chatDrafts[id] ?? "" }, set: { chatDrafts[id] = $0 })
    }

    private func sendChat(_ id: UUID) {
        let text = (chatDrafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard model.sendCodexMessage(text, for: id, imageURL: chatImages[id]) else { return }
        chatDrafts[id] = ""
        chatImages[id] = nil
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
