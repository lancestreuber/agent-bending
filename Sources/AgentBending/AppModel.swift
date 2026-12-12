import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import AVFoundation

struct AppSettings: Codable {
    var gestures: [GestureTemplate] = {
        var arm = GestureTemplate(name: "Open palm: arm / disarm", action: .toggleArm)
        var start = GestureTemplate(name: "Pinch outward: start Wispr", action: .wisprStart)
        var finish = GestureTemplate(name: "Grab inward: finish Wispr", action: .wisprFinish)
        var cancel = GestureTemplate(name: "Two fists: cancel Wispr", action: .wisprCancel)
        cancel.requiresLeftFist = true
        cancel.requiresTwoHands = true
        var discord = GestureTemplate(name: "Left fist + D: Discord", action: .openApp)
        discord.argument = "Discord"
        discord.requiresLeftFist = true
        discord.requiresTwoHands = true
        var terminal = GestureTemplate(name: "Left fist + T: Terminal", action: .openApp)
        terminal.argument = "Terminal"
        terminal.requiresLeftFist = true
        terminal.requiresTwoHands = true
        terminal.isASLTReference = true
        return [arm, start, finish, cancel, discord, terminal]
    }()
    var wisprToggleShortcut = "fn+space"
    var wisprCancelShortcut = "escape"
    var practiceMode = true
    var autoArmOnStart = true
}

struct RecordingResult {
    let gestureID: UUID
    let succeeded: Bool
    let message: String
}

extension AppSettings {
    private enum CodingKeys: String, CodingKey {
        case gestures, wisprToggleShortcut, wisprCancelShortcut, practiceMode, autoArmOnStart
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        gestures = try values.decode([GestureTemplate].self, forKey: .gestures)
        wisprToggleShortcut = try values.decode(String.self, forKey: .wisprToggleShortcut)
        wisprCancelShortcut = try values.decode(String.self, forKey: .wisprCancelShortcut)
        practiceMode = try values.decodeIfPresent(Bool.self, forKey: .practiceMode) ?? true
        autoArmOnStart = try values.decodeIfPresent(Bool.self, forKey: .autoArmOnStart) ?? true
    }
}

@MainActor final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published private(set) var tracking = false
    @Published private(set) var armed = false
    @Published private(set) var studioOpen = false
    @Published private(set) var handSeen = false
    @Published private(set) var status = "Stopped"
    @Published private(set) var trainingID: UUID?
    @Published private(set) var trainingCountdown = 0
    @Published private(set) var recording = false
    @Published private(set) var recordingProgress = 0.0
    @Published private(set) var recordingResult: RecordingResult?
    @Published private(set) var skeletons: [HandSkeleton] = []
    @Published private(set) var cameraImageSize = CGSize(width: 4, height: 3)
    @Published private(set) var actionChoices = ActionCatalog.available()
    @Published private(set) var gestureIndicators: [UUID: GestureIndicator] = [:]

    private let camera = CameraService()
    var previewSession: AVCaptureSession { camera.previewSession }
    private var recent: [HandSample] = []
    private var recordingFrames: [[Double]] = []
    private var recordingTimer: Timer?
    private var recordingStartedAt: Date?
    private var recordingWindowSeconds = 2.0
    private var recordingMissingFrames = 0
    private var recordingInvalidReason: String?
    private var trainingSession: UUID?
    private var repeatGate = GestureRepeatGate()
    private var pendingMatchID: UUID?
    private var pendingMatchCount = 0
    private var wisprActive = false
    private var lastIndicatorAt = Date.distantPast
    private var dynamicGreenUntil: [UUID: Date] = [:]
    private var rawIndicators: [UUID: GestureIndicator] = [:]
    private var lastRawIndicatorAt = Date.distantPast
    private var indicatorExpiryTimer: Timer?
    private let settingsURL: URL

    init() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentBending", isDirectory: true)
        settingsURL = directory.appendingPathComponent("settings.json")
        settings = (try? Data(contentsOf: settingsURL)).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        for index in settings.gestures.indices where settings.gestures[index].examples.isEmpty && settings.gestures[index].threshold == 0.24 {
            settings.gestures[index].threshold = 0.18
        }
        camera.onFrame = { [weak self] sample, skeletons, imageSize in
            guard let self, self.tracking else { return }
            self.skeletons = skeletons
            if self.cameraImageSize != imageSize { self.cameraImageSize = imageSize }
            self.receive(sample)
        }
        camera.onError = { [weak self] error in self?.status = error }
        save()
    }

    func start() {
        guard !tracking else { return }
        tracking = true
        armed = settings.autoArmOnStart && !studioOpen
        status = "Starting camera…"
        camera.start()
    }

    func stop() {
        indicatorExpiryTimer?.invalidate()
        indicatorExpiryTimer = nil
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        recordingTimer?.invalidate()
        recordingTimer = nil
        trainingSession = nil
        camera.stop()
        tracking = false
        armed = false
        recording = false
        trainingID = nil
        trainingCountdown = 0
        recordingProgress = 0
        recordingResult = nil
        recent.removeAll()
        repeatGate.reset()
        pendingMatchID = nil
        pendingMatchCount = 0
        handSeen = false
        skeletons = []
        gestureIndicators = [:]
        status = "Stopped"
    }

    func toggleTracking() { tracking ? stop() : start() }

    func toggleArmed() {
        guard tracking, !studioOpen else { return }
        armed.toggle()
        recent.removeAll()
        repeatGate.reset()
        pendingMatchID = nil
        pendingMatchCount = 0
        status = armed ? "Armed" : "Watching, disarmed"
    }

    func studioDidOpen() {
        studioOpen = true
        armed = false
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        gestureIndicators = [:]
        recent.removeAll()
        pendingMatchID = nil
        pendingMatchCount = 0
        repeatGate.reset()
        status = "Studio practice: commands paused"
    }

    func studioDidClose() {
        studioOpen = false
        armed = tracking && settings.autoArmOnStart
        recent.removeAll()
        pendingMatchID = nil
        pendingMatchCount = 0
        repeatGate.reset()
        status = tracking ? (armed ? "Armed" : "Watching, disarmed") : "Stopped"
    }

    func setPracticeMode(_ enabled: Bool) {
        settings.practiceMode = enabled
        save()
        status = studioOpen ? "Studio practice: commands paused" : enabled ? "Practice mode: commands paused" : "Live commands enabled"
    }

    func setAutoArm(_ enabled: Bool) {
        settings.autoArmOnStart = enabled
        save()
        if studioOpen { status = "Studio practice: commands paused" }
    }

    @discardableResult func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(settings)
            try data.write(to: settingsURL, options: .atomic)
            return true
        } catch {
            status = "Could not save settings: \(error.localizedDescription)"
            return false
        }
    }

    func addGesture() {
        settings.gestures.append(GestureTemplate(name: "New gesture", action: .shortcut))
        save()
    }

    func refreshActions() { actionChoices = ActionCatalog.available() }

    func reloadSettings() {
        guard let data = try? Data(contentsOf: settingsURL),
              let updated = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            status = "Could not reload settings"
            return
        }
        settings = updated
        refreshActions()
        gestureIndicators = [:]
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        recent.removeAll()
        repeatGate.reset()
        pendingMatchID = nil
        status = "Gesture bindings reloaded"
    }

    func apply(_ choice: ActionChoice, to id: UUID) {
        guard let index = settings.gestures.firstIndex(where: { $0.id == id }) else { return }
        settings.gestures[index].action = choice.action
        settings.gestures[index].argument = choice.argument
        settings.gestures[index].appFilter = choice.appFilter
        save()
        status = "Assigned: \(choice.title)"
    }

    func removeGesture(_ id: UUID) {
        settings.gestures.removeAll { $0.id == id }
        gestureIndicators.removeValue(forKey: id)
        if trainingID == id {
            recordingTimer?.invalidate()
            recordingTimer = nil
            trainingSession = nil
            trainingID = nil
            recording = false
            trainingCountdown = 0
            recordingProgress = 0
        }
        if recordingResult?.gestureID == id { recordingResult = nil }
        save()
    }

    func train(_ id: UUID) {
        guard tracking, trainingID == nil, settings.gestures.contains(where: { $0.id == id }) else {
            status = "Start tracking before recording a gesture."
            return
        }
        armed = false
        recordingResult = nil
        recordingProgress = 0
        gestureIndicators = [:]
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        recent.removeAll()
        repeatGate.reset()
        pendingMatchID = nil
        pendingMatchCount = 0
        trainingID = id
        let template = settings.gestures.first(where: { $0.id == id })!
        let maximum = min(4.0, max(0.75, template.captureSeconds))
        let knownHold = template.motion == .hold || (template.motion == .automatic && !template.examples.isEmpty && !GestureMatcher.isDynamic(template))
        recordingWindowSeconds = knownHold ? min(maximum, 0.7) : maximum
        trainingCountdown = 3
        status = "Get ready: 3"
        let session = UUID()
        trainingSession = session
        countDown(session)
    }

    private func countDown(_ session: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.trainingSession == session, self.tracking else { return }
            self.trainingCountdown -= 1
            if self.trainingCountdown > 0 {
                self.status = "Get ready: \(self.trainingCountdown)"
                self.countDown(session)
            } else {
                self.beginRecording(session)
            }
        }
    }

    private func beginRecording(_ session: UUID) {
        guard trainingSession == session else { return }
        recordingFrames.removeAll()
        recordingMissingFrames = 0
        recordingInvalidReason = nil
        recordingStartedAt = Date()
        recordingProgress = 0
        recording = true
        status = "Perform the gesture now"
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self, self.trainingSession == session, let started = self.recordingStartedAt else {
                    timer.invalidate()
                    return
                }
                self.recordingProgress = min(1, Date().timeIntervalSince(started) / self.recordingWindowSeconds)
                if self.recordingProgress >= 1 { self.finishRecording(session) }
            }
        }
    }

    private func finishRecording(_ session: UUID) {
        guard recording, trainingSession == session, let id = trainingID else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        recording = false
        trainingID = nil
        trainingSession = nil
        recordingProgress = 1
        recent.removeAll()
        pendingMatchID = nil
        pendingMatchCount = 0
        guard recordingInvalidReason == nil,
              let index = settings.gestures.firstIndex(where: { $0.id == id }),
              recordingFrames.count >= (GestureMatcher.isDynamic(settings.gestures[index]) ? 8 : 4) else {
            let message = recordingInvalidReason ?? "Not enough clear hand frames. Try again."
            status = message
            recordingResult = RecordingResult(gestureID: id, succeeded: false, message: message)
            return
        }
        guard let example = GestureMatcher.prepareExample(recordingFrames, motion: settings.gestures[index].motion) else {
            let message = "No clear movement was captured. Try again, or choose Hold for a static pose."
            status = message
            recordingResult = RecordingResult(gestureID: id, succeeded: false, message: message)
            return
        }
        settings.gestures[index].examples.append(example)
        guard save() else {
            settings.gestures[index].examples.removeLast()
            recordingResult = RecordingResult(gestureID: id, succeeded: false, message: "Could not save the example. Try again.")
            return
        }
        let count = settings.gestures[index].examples.count
        let message = count >= 5 ? "Saved example \(count) · ready to practice" : "Saved example \(count) · \(count)/5 needed"
        status = message
        recordingResult = RecordingResult(gestureID: id, succeeded: true, message: message)
    }

    private func receive(_ sample: HandSample?) {
        guard tracking else { return }
        if repeatGate.observe(sample) {
            recent.removeAll()
            pendingMatchID = nil
            pendingMatchCount = 0
        }
        if status == "Starting camera…" || status == "Switching camera…" {
            status = studioOpen ? "Studio practice: commands paused" : armed ? "Armed" : "Watching, disarmed"
        }
        handSeen = sample != nil
        guard let sample else {
            updateIndicators([:])
            recent.removeAll()
            pendingMatchID = nil
            pendingMatchCount = 0
            if recording {
                recordingMissingFrames += 1
                if recordingMissingFrames >= 3 { recordingInvalidReason = "Hand tracking was lost. Try again." }
            }
            return
        }
        if recording {
            guard let template = settings.gestures.first(where: { $0.id == trainingID }) else { return }
            let twoHands = template.requiresTwoHands || template.requiresLeftFist
            guard let features = sample.combinedFeatures(twoHands: twoHands),
                  !template.requiresLeftFist || sample.leftFist else {
                recordingInvalidReason = template.requiresLeftFist ? "Keep the left fist and right hand visible throughout." : "Keep both hands visible throughout."
                return
            }
            recordingMissingFrames = 0
            if recordingInvalidReason == nil { recordingFrames.append(features) }
            return
        }
        guard trainingID == nil else { return }
        recent.append(sample)
        if recent.count > 60 { recent.removeFirst() }
        let rightHand = skeletons.first(where: { $0.handedness == "Right" }) ?? skeletons.first
        let tFeedback = ASLTCoach.evaluate(rightHand)
        let looksLikeT = tFeedback.fingersCurled && tFeedback.thumbInGap
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        if Date().timeIntervalSince(lastIndicatorAt) >= 0.1 {
            let current = GestureMatcher.indicators(recent, templates: settings.gestures, app: appName, aslTMatch: looksLikeT, ignoreAppFilter: studioOpen)
            updateIndicators(current)
            lastIndicatorAt = Date()
        }
        guard !studioOpen, recent.count >= 4 else { return }
        let window = recent
        let eligible = settings.gestures.filter { armed || $0.action == .toggleArm }
        guard let gesture = GestureMatcher.bestMatch(window, templates: eligible, app: appName, aslTMatch: looksLikeT) else {
            pendingMatchID = nil
            pendingMatchCount = 0
            return
        }
        guard repeatGate.permits(gesture, at: Date()) else {
            pendingMatchID = nil
            pendingMatchCount = 0
            return
        }
        pendingMatchCount = pendingMatchID == gesture.id ? pendingMatchCount + 1 : 1
        pendingMatchID = gesture.id
        guard pendingMatchCount >= 3 else { return }
        pendingMatchID = nil
        pendingMatchCount = 0
        repeatGate.didTrigger(gesture, sample: sample, at: Date())
        recent.removeAll()
        run(gesture)
    }

    private func updateIndicators(_ current: [UUID: GestureIndicator]) {
        let now = Date()
        rawIndicators = current
        lastRawIndicatorAt = now
        for gesture in settings.gestures where current[gesture.id] == .green && GestureMatcher.isDynamic(gesture) {
            dynamicGreenUntil[gesture.id] = now.addingTimeInterval(0.8)
        }
        dynamicGreenUntil = dynamicGreenUntil.filter { $0.value > now }
        renderIndicators()
        if !dynamicGreenUntil.isEmpty && indicatorExpiryTimer == nil {
            indicatorExpiryTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.dynamicGreenUntil = self.dynamicGreenUntil.filter { $0.value > Date() }
                    if Date().timeIntervalSince(self.lastRawIndicatorAt) > 0.2 { self.rawIndicators = [:] }
                    self.renderIndicators()
                    if self.dynamicGreenUntil.isEmpty {
                        self.indicatorExpiryTimer?.invalidate()
                        self.indicatorExpiryTimer = nil
                    }
                }
            }
        }
    }

    private func renderIndicators() {
        var display = rawIndicators
        for id in dynamicGreenUntil.keys { display[id] = .green }
        gestureIndicators = display
    }

    private func run(_ gesture: GestureTemplate) {
        guard !studioOpen else { return }
        if settings.practiceMode && gesture.action != .toggleArm {
            status = "Practice match: \(gesture.name)"
            return
        }
        switch gesture.action {
        case .toggleArm: toggleArmed()
        case .wisprStart:
            guard !wisprActive else { return }
            if sendShortcut(settings.wisprToggleShortcut) { wisprActive = true; status = "Wispr started" }
        case .wisprFinish:
            guard wisprActive else { status = "Wispr state unknown; start it with a gesture first"; return }
            if sendShortcut(settings.wisprToggleShortcut) { wisprActive = false; status = "Wispr finished" }
        case .wisprCancel:
            guard wisprActive else { return }
            if sendShortcut(settings.wisprCancelShortcut) { wisprActive = false; status = "Wispr cancelled" }
        case .openApp:
            let name = gesture.argument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { status = "Set an app name for \(gesture.name)"; return }
            if let running = NSWorkspace.shared.runningApplications.first(where: {
                $0.activationPolicy == .regular && $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame
            }) {
                status = running.activate(options: [.activateAllWindows]) ? "Switched to \(name)" : "Could not activate \(name)"
                return
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", name]
            do { try process.run(); status = "Opening \(name)" }
            catch { status = "Could not open \(name): \(error.localizedDescription)" }
        case .shortcut:
            if sendShortcut(gesture.argument) { status = "Ran \(gesture.name)" }
        case .browser:
            runBrowser(gesture.argument)
        case .herdr:
            runHerdr(gesture.argument)
        }
    }

    private func runBrowser(_ command: String) {
        let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let supported = ["com.brave.Browser", "com.google.Chrome", "com.apple.Safari"]
        guard supported.contains(bundle) else { status = "Browser command needs Brave, Chrome, or Safari in front"; return }
        let safari = bundle == "com.apple.Safari"
        let shortcuts: [String: String] = [
            "nextTab": safari ? "ctrl+tab" : "cmd+opt+right",
            "previousTab": safari ? "ctrl+shift+tab" : "cmd+opt+left",
            "newTab": "cmd+t", "back": "cmd+left", "forward": "cmd+right", "reload": "cmd+r"
        ]
        guard let shortcut = shortcuts[command] else { status = "Unknown browser command"; return }
        if sendShortcut(shortcut) { status = "Browser: \(command)" }
    }

    private func runHerdr(_ command: String) {
        guard let application = NSWorkspace.shared.frontmostApplication,
              ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable"].contains(application.bundleIdentifier ?? "") else {
            status = "Herdr command needs a terminal in front"
            return
        }
        let element = AXUIElementCreateApplication(application.processIdentifier)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { status = "Cannot verify the Herdr window"; return }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
              let title = title as? String, title.localizedCaseInsensitiveContains("herdr") else {
            status = "Focus a terminal window titled Herdr"
            return
        }
        let keys: [String: String] = ["nextTab": "n", "previousTab": "p", "nextPane": "tab", "previousPane": "shift+tab", "workspaces": "w"]
        guard let key = keys[command] else { status = "Unknown Herdr command"; return }
        guard sendShortcut("ctrl+b") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self else { return }
            if self.sendShortcut(key) { self.status = "Herdr: \(command)" }
        }
    }

    @discardableResult func sendShortcut(_ specification: String) -> Bool {
        guard AXIsProcessTrusted() else {
            status = "Enable Accessibility for Agent Bending to send shortcuts."
            return false
        }
        let parts = specification.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.last, let code = KeyCodes.lookup[key] else {
            status = "Invalid shortcut: \(specification)"
            return false
        }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            case "fn": flags.insert(.maskSecondaryFn)
            default: status = "Invalid modifier: \(modifier)"; return false
            }
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { return false }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}

private enum KeyCodes {
    static let lookup: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
        "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22,
        "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32,
        "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "escape": 53,
        "left": 123, "right": 124, "down": 125, "up": 126
    ]
}
