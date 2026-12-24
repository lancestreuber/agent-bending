import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import AVFoundation

struct AppSettings: Codable {
    var gestures: [GestureTemplate] = []
    var wisprToggleShortcut = "fn+space"
    var wisprCancelShortcut = "escape"
    var practiceMode = true
    var autoArmOnStart = true
    var trackingOnLaunch = false
}

struct RecordingResult {
    let gestureID: UUID
    let succeeded: Bool
    let message: String
}

extension AppSettings {
    private enum CodingKeys: String, CodingKey {
        case gestures, wisprToggleShortcut, wisprCancelShortcut, practiceMode, autoArmOnStart, trackingOnLaunch
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        gestures = try values.decode([GestureTemplate].self, forKey: .gestures)
        wisprToggleShortcut = try values.decode(String.self, forKey: .wisprToggleShortcut)
        wisprCancelShortcut = try values.decode(String.self, forKey: .wisprCancelShortcut)
        practiceMode = try values.decodeIfPresent(Bool.self, forKey: .practiceMode) ?? true
        autoArmOnStart = try values.decodeIfPresent(Bool.self, forKey: .autoArmOnStart) ?? true
        trackingOnLaunch = try values.decodeIfPresent(Bool.self, forKey: .trackingOnLaunch) ?? false
    }
}

@MainActor final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published private(set) var tracking = false
    @Published private(set) var armed = false
    @Published private(set) var studioOpen = false
    @Published private(set) var studioFocused = false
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
    @Published private(set) var codexBusy = false
    @Published private(set) var codexMessage = ""
    @Published private(set) var codexActivity = ""
    @Published private(set) var codexTargetID: UUID?
    @Published private(set) var codexConversations: [UUID: CodexConversation] = [:]
    @Published private(set) var scriptTestBusy = false
    @Published private(set) var scriptTestResult = ""
    @Published private(set) var scriptTestGestureID: UUID?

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
    private var activationGate = GestureActivationGate()
    private var focusGate = GestureFocusGate()
    private var resumeArmed = false
    private var lastIndicatorAt = Date.distantPast
    private var dynamicGreenUntil: [UUID: Date] = [:]
    private var rawIndicators: [UUID: GestureIndicator] = [:]
    private var lastRawIndicatorAt = Date.distantPast
    private var lastLoggedRecognition: [UUID: Date] = [:]
    private var lastLoggedSuppression: [String: Date] = [:]
    private var indicatorExpiryTimer: Timer?
    private let settingsURL: URL

    private var liveStatus: String {
        if !tracking { return "Stopped" }
        if settings.practiceMode { return "Practice mode: commands paused" }
        return armed ? "Armed" : "Watching, disarmed"
    }

    init() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentBending", isDirectory: true)
        settingsURL = directory.appendingPathComponent("settings.json")
        settings = (try? Data(contentsOf: settingsURL)).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        codexConversations = Dictionary(uniqueKeysWithValues: settings.gestures.map { ($0.id, CodexConversationStore.load($0.id)) })
        for index in settings.gestures.indices where settings.gestures[index].examples.isEmpty && settings.gestures[index].threshold == 0.24 {
            settings.gestures[index].threshold = 0.18
        }
        camera.onFrame = { [weak self] sample, skeletons, imageSize in
            guard let self, self.tracking else { return }
            self.skeletons = skeletons
            if self.cameraImageSize != imageSize { self.cameraImageSize = imageSize }
            self.receive(sample)
        }
        camera.onError = { [weak self] error in
            self?.status = error
            DiagnosticLog.record("camera_error")
        }
        save()
        DiagnosticLog.record("app_started", state: settings.trackingOnLaunch ? "tracking_restore_on" : "tracking_restore_off")
    }

    func start(source: String = "app") {
        guard !tracking else { return }
        tracking = true
        settings.trackingOnLaunch = true
        save()
        resumeArmed = settings.autoArmOnStart
        armed = resumeArmed && !studioFocused
        status = "Starting camera…"
        DiagnosticLog.record("tracking_started", state: source)
        camera.start()
    }

    func stop(source: String = "app") {
        indicatorExpiryTimer?.invalidate()
        indicatorExpiryTimer = nil
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        recordingTimer?.invalidate()
        recordingTimer = nil
        trainingSession = nil
        camera.stop()
        tracking = false
        settings.trackingOnLaunch = false
        save()
        armed = false
        resumeArmed = false
        focusGate.pause()
        recording = false
        trainingID = nil
        trainingCountdown = 0
        recordingProgress = 0
        recordingResult = nil
        recent.removeAll()
        repeatGate.reset()
        activationGate.reset()
        handSeen = false
        skeletons = []
        gestureIndicators = [:]
        status = "Stopped"
        DiagnosticLog.record("tracking_stopped", state: source)
    }

    func toggleTracking(source: String = "app") { tracking ? stop(source: source) : start(source: source) }

    func toggleArmed() {
        guard tracking, !studioFocused else { return }
        armed.toggle()
        resumeArmed = armed
        recent.removeAll()
        repeatGate.reset()
        activationGate.reset()
        status = armed ? "Armed" : "Watching, disarmed"
        DiagnosticLog.record(armed ? "gestures_armed" : "gestures_disarmed")
    }

    func studioDidOpen() {
        studioOpen = true
        setStudioFocused(true)
    }

    func studioDidClose() {
        studioOpen = false
        setStudioFocused(false)
    }

    func setStudioFocused(_ focused: Bool) {
        let practicing = studioOpen && focused
        guard practicing != studioFocused else { return }
        if practicing {
            resumeArmed = armed
            armed = false
            focusGate.pause()
        } else {
            armed = tracking && resumeArmed
            let visible = Set(rawIndicators.filter { $0.value == .green || $0.value == .yellow }.map(\.key))
            focusGate.resume(blocking: visible)
            for id in visible {
                if let gesture = settings.gestures.first(where: { $0.id == id }) {
                    DiagnosticLog.record("focus_gesture_blocked", gesture: gesture)
                }
            }
        }
        studioFocused = practicing
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        gestureIndicators = [:]
        recent.removeAll()
        activationGate.reset()
        repeatGate.reset()
        status = practicing ? "Studio practice: commands paused" : liveStatus
        DiagnosticLog.record(practicing ? "studio_focused" : "studio_unfocused", state: armed ? "armed" : "disarmed")
    }

    func setPracticeMode(_ enabled: Bool) {
        settings.practiceMode = enabled
        save()
        status = studioFocused ? "Studio practice: commands paused" : enabled ? "Practice mode: commands paused" : "Live commands enabled"
        DiagnosticLog.record(enabled ? "practice_enabled" : "practice_disabled")
    }

    func setAutoArm(_ enabled: Bool) {
        settings.autoArmOnStart = enabled
        save()
        if studioFocused {
            resumeArmed = enabled
            status = "Studio practice: commands paused"
        }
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
        if let id = settings.gestures.last?.id { codexConversations[id] = CodexConversation() }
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
        codexConversations = Dictionary(uniqueKeysWithValues: settings.gestures.map { ($0.id, CodexConversationStore.load($0.id)) })
        refreshActions()
        gestureIndicators = [:]
        dynamicGreenUntil = [:]
        rawIndicators = [:]
        recent.removeAll()
        repeatGate.reset()
        activationGate.reset()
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

    @discardableResult func sendCodexMessage(_ text: String, for id: UUID, imageURL: URL? = nil) -> Bool {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !codexBusy, !request.isEmpty,
              let gesture = settings.gestures.first(where: { $0.id == id }) else { return false }
        var conversation = codexConversations[id] ?? CodexConversationStore.load(id)
        let priorHistory = conversation.messages
        conversation.messages.append(CodexChatMessage(role: "user", text: request + (imageURL.map { " [Screenshot: \($0.lastPathComponent)]" } ?? "")))
        do { try CodexConversationStore.save(conversation, for: id) }
        catch { codexMessage = "Could not save chat: \(error.localizedDescription)"; return false }
        codexConversations[id] = conversation
        let sessionID = conversation.sessionID
        let related = settings.gestures.filter { $0.id != id }.map { other in
            let chat = codexConversations[other.id] ?? CodexConversationStore.load(other.id)
            let recent = chat.messages.suffix(2).map(\.text).joined(separator: " / ")
            return "\(other.name) [\(other.id.uuidString)]: \(other.action.rawValue); recent chat: \(String(recent.prefix(300)))"
        }.joined(separator: "\n")
        let lastTest = conversation.lastTestResult
        let binding = "\(gesture.action.rawValue); argument: \(gesture.argument); frontmost-app restriction: \(gesture.appFilter.isEmpty ? "none" : gesture.appFilter)"
        let script = gesture.action == .runScript ? (try? String(contentsOf: ScriptAction.url(for: id), encoding: .utf8)) ?? "" : ""
        let runningApps = Array(Set(NSWorkspace.shared.runningApplications.compactMap(\.localizedName))).sorted().prefix(40).joined(separator: ", ")
        let computerContext = "Frontmost app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"); running apps: \(runningApps). Codex can inspect local apps and files with read-only commands; it has no live screen view."
        codexBusy = true
        codexTargetID = id
        codexMessage = ""
        codexActivity = "Thinking…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try CodexActionPlanner.plan(request, sessionID: sessionID, history: priorHistory,
                                                               gestureName: gesture.name, currentBinding: binding,
                                                               savedScript: script, computerContext: computerContext,
                                                               otherGestures: related, testResult: lastTest, imageURL: imageURL,
                                                               onProgress: { [weak self] activity in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.codexTargetID == id, self.codexBusy else { return }
                    self.codexActivity = activity
                }
            }) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.codexBusy = false
                self.codexActivity = ""
                guard self.settings.gestures.contains(where: { $0.id == id }) else { return }
                var updated = self.codexConversations[id] ?? CodexConversationStore.load(id)
                switch result {
                case .success(let turn):
                    updated.sessionID = turn.sessionID
                    updated.messages.append(CodexChatMessage(role: "assistant", text: turn.proposal.chatReply))
                    updated.proposal = turn.proposal.resolvedAction == nil ? nil : turn.proposal
                case .failure(let error):
                    self.codexMessage = error.localizedDescription
                }
                self.codexConversations[id] = updated
                do { try CodexConversationStore.save(updated, for: id) }
                catch { self.codexMessage = "Could not save chat: \(error.localizedDescription)" }
            }
        }
        return true
    }

    func applyCodexProposal(to id: UUID) {
        guard let proposal = codexConversations[id]?.proposal,
              let action = proposal.resolvedAction else { return }
        if action == .runScript {
            do { try ScriptAction.save(proposal.script, for: id) }
            catch { codexMessage = "Could not save the script: \(error.localizedDescription)"; return }
        }
        apply(ActionChoice("codex", "Codex", proposal.summary, "", action, proposal.argument, proposal.appFilter), to: id)
        codexConversations[id]?.proposal = nil
        codexConversations[id]?.lastTestResult = ""
        if let conversation = codexConversations[id] { try? CodexConversationStore.save(conversation, for: id) }
        codexMessage = ""
    }

    func testScript(for id: UUID) {
        guard studioOpen, !scriptTestBusy,
              settings.gestures.contains(where: { $0.id == id && $0.action == .runScript }) else { return }
        scriptTestBusy = true
        scriptTestGestureID = id
        scriptTestResult = "Running the saved script once…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = ScriptAction.run(id)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scriptTestBusy = false
                self.scriptTestResult = (result.succeeded ? "Script exited successfully: " : "Script failed: ") + result.message
                self.codexConversations[id]?.lastTestResult = self.scriptTestResult
                if let conversation = self.codexConversations[id] { try? CodexConversationStore.save(conversation, for: id) }
                if let gesture = self.settings.gestures.first(where: { $0.id == id }) {
                    DiagnosticLog.record(result.succeeded ? "script_test_succeeded" : "script_test_failed", gesture: gesture)
                }
            }
        }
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
        activationGate.reset()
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
        activationGate.reset()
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
        while settings.gestures[index].exampleHands.count < settings.gestures[index].examples.count - 1 {
            settings.gestures[index].exampleHands.append(.right)
        }
        settings.gestures[index].exampleHands.append(settings.gestures[index].primaryHand)
        guard save() else {
            settings.gestures[index].examples.removeLast()
            settings.gestures[index].exampleHands.removeLast()
            recordingResult = RecordingResult(gestureID: id, succeeded: false, message: "Could not save the example. Try again.")
            return
        }
        let count = GestureMatcher.compatibleExampleCount(settings.gestures[index])
        let message = count >= 5 ? "Saved example \(count) · ready to practice" : "Saved example \(count) · \(count)/5 needed"
        status = message
        recordingResult = RecordingResult(gestureID: id, succeeded: true, message: message)
    }

    private func receive(_ sample: HandSample?) {
        guard tracking else { return }
        if repeatGate.observe(sample) {
            recent.removeAll()
            activationGate.reset()
            DiagnosticLog.record("held_gesture_released")
        }
        if status == "Starting camera…" || status == "Switching camera…" {
            status = studioFocused ? "Studio practice: commands paused" : liveStatus
        }
        handSeen = sample != nil
        guard let sample else {
            focusGate.pause()
            updateIndicators([:])
            recent.removeAll()
            activationGate.reset()
            if recording {
                recordingMissingFrames += 1
                let twoHands = settings.gestures.first(where: { $0.id == trainingID }).map { $0.requiresTwoHands || $0.requiresLeftFist } ?? false
                if recordingMissingFrames >= (twoHands ? 3 : 6) {
                    recordingInvalidReason = twoHands ? "Keep both hands visible while recording." : "Keep the selected hand visible while recording."
                }
            }
            return
        }
        if recording {
            guard let template = settings.gestures.first(where: { $0.id == trainingID }) else { return }
            let twoHands = template.requiresTwoHands || template.requiresLeftFist
            guard let features = sample.features(for: template.primaryHand) else {
                recordingMissingFrames += 1
                if twoHands || recordingMissingFrames >= 6 {
                    recordingInvalidReason = "Keep the \(template.primaryHand.rawValue.lowercased()) hand visible while recording."
                }
                return
            }
            guard !twoHands || (sample.otherHandVisible(primary: template.primaryHand) &&
                                (!template.requiresLeftFist || sample.otherHandFist(primary: template.primaryHand))) else {
                recordingInvalidReason = template.requiresLeftFist ? "Keep the other hand in a fist throughout." : "Keep the required hands visible throughout."
                return
            }
            recordingMissingFrames = 0
            if recordingInvalidReason == nil { recordingFrames.append(features) }
            return
        }
        guard trainingID == nil else { return }
        recent.append(sample)
        if recent.count > 100 { recent.removeFirst() }
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        if Date().timeIntervalSince(lastIndicatorAt) >= 0.1 {
            let current = GestureMatcher.indicators(recent, templates: settings.gestures, app: appName, ignoreAppFilter: studioFocused)
            updateIndicators(current)
            lastIndicatorAt = Date()
        }
        guard !studioFocused, recent.count >= 4 else { return }
        let window = recent
        let eligible = settings.gestures.filter { armed || $0.action == .toggleArm }
        guard let gesture = GestureMatcher.bestMatch(window, templates: eligible, app: appName) else {
            activationGate.reset()
            return
        }
        guard focusGate.permits(gesture.id) else {
            activationGate.reset()
            logSuppression("focus_blocked", gesture: gesture)
            return
        }
        guard repeatGate.permits(gesture, at: Date()) else {
            activationGate.reset()
            logSuppression("repeat_blocked", gesture: gesture)
            return
        }
        if !GestureMatcher.isDynamic(gesture), GestureMatcher.isHandMoving(window, hand: gesture.primaryHand) {
            activationGate.reset()
            logSuppression("static_during_motion", gesture: gesture)
            return
        }
        guard activationGate.observe(gesture, at: Date()) else { return }
        repeatGate.didTrigger(gesture, sample: sample, at: Date())
        recent.removeAll()
        run(gesture)
    }

    private func updateIndicators(_ current: [UUID: GestureIndicator]) {
        let now = Date()
        if !studioFocused && recent.count >= 4 {
            for id in focusGate.update(current) {
                if let gesture = settings.gestures.first(where: { $0.id == id }) {
                    DiagnosticLog.record("focus_gesture_released", gesture: gesture)
                }
            }
        }
        for gesture in settings.gestures where current[gesture.id] == .green && rawIndicators[gesture.id] != .green {
            let last = lastLoggedRecognition[gesture.id] ?? .distantPast
            if now.timeIntervalSince(last) >= 2 {
                DiagnosticLog.record("recognized_green", gesture: gesture,
                                     state: studioFocused ? "studio" : armed ? "armed" : "disarmed")
                lastLoggedRecognition[gesture.id] = now
            }
        }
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

    private func logSuppression(_ reason: String, gesture: GestureTemplate) {
        let key = "\(reason):\(gesture.id.uuidString)"
        let now = Date()
        guard now.timeIntervalSince(lastLoggedSuppression[key] ?? .distantPast) >= 3 else { return }
        lastLoggedSuppression[key] = now
        DiagnosticLog.record(reason, gesture: gesture)
    }

    private func renderIndicators() {
        var display = rawIndicators
        for id in dynamicGreenUntil.keys { display[id] = .green }
        gestureIndicators = display
    }

    private func run(_ gesture: GestureTemplate) {
        guard !studioFocused else { return }
        if settings.practiceMode && gesture.action != .toggleArm {
            status = "Practice match: \(gesture.name)"
            DiagnosticLog.record("practice_match", gesture: gesture)
            return
        }
        DiagnosticLog.record("action_triggered", gesture: gesture)
        switch gesture.action {
        case .toggleArm: toggleArmed()
        case .wisprStart:
            requestWispr("start-hands-free", gesture: gesture)
        case .wisprFinish:
            requestWispr("stop-hands-free", gesture: gesture)
        case .wisprCancel:
            if sendShortcut(settings.wisprCancelShortcut) {
                status = "Wispr cancel shortcut sent"
                DiagnosticLog.record("wispr_cancel_shortcut_sent", gesture: gesture)
            }
        case .openApp:
            let name = gesture.argument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { status = "Set an app name for \(gesture.name)"; return }
            // Launch Services reuses an existing instance unless -n is supplied.
            // NSRunningApplication.activate can return false for apps such as
            // Discord after an in-place update, despite the app still running.
            status = "Switching to \(name)"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-a", name]
                let failure: String?
                do {
                    try process.run()
                    process.waitUntilExit()
                    failure = process.terminationStatus == 0 ? nil : "open exited with status \(process.terminationStatus)"
                } catch {
                    failure = error.localizedDescription
                }
                DispatchQueue.main.async { [weak self] in
                    self?.status = failure == nil ? "Switched to \(name)" : "Could not open \(name): \(failure!)"
                    DiagnosticLog.record(failure == nil ? "app_open_succeeded" : "app_open_failed", gesture: gesture)
                }
            }
        case .shortcut:
            if sendShortcut(gesture.argument) { status = "Ran \(gesture.name)" }
        case .typeText:
            if sendText(gesture.argument) { status = "Typed text for \(gesture.name)" }
        case .runScript:
            status = "Running \(gesture.name)"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = ScriptAction.run(gesture.id)
                DispatchQueue.main.async { [weak self] in
                    self?.status = result.succeeded ? "Completed \(gesture.name)" : "Script failed: \(result.message)"
                    DiagnosticLog.record(result.succeeded ? "script_succeeded" : "script_failed", gesture: gesture)
                }
            }
        case .browser:
            runBrowser(gesture.argument)
        case .herdr:
            runHerdr(gesture.argument)
        }
    }

    private func requestWispr(_ command: String, gesture: GestureTemplate) {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.wispr-flow") != nil else {
            status = "Wispr Flow is not installed."
            DiagnosticLog.record("wispr_app_missing", gesture: gesture)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", "wispr-flow://\(command)"]
        do {
            try process.run()
            status = command == "start-hands-free" ? "Requested Wispr start" : "Requested Wispr finish"
            DiagnosticLog.record(command == "start-hands-free" ? "wispr_start_dispatched" : "wispr_finish_dispatched", gesture: gesture)
        } catch {
            status = "Could not contact Wispr Flow: \(error.localizedDescription)"
            DiagnosticLog.record("wispr_dispatch_failed", gesture: gesture)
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

    @discardableResult func sendText(_ value: String) -> Bool {
        guard AXIsProcessTrusted() else {
            status = "Enable Accessibility for Agent Bending to type text."
            return false
        }
        let units = Array(value.utf16)
        guard !units.isEmpty, units.count <= 500 else {
            status = "Text must contain 1–500 UTF-16 units."
            return false
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
            status = "Could not create text events."
            return false
        }
        units.withUnsafeBufferPointer { buffer in
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
        }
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
