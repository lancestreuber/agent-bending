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
        var discord = GestureTemplate(name: "Left fist + D: Discord", action: .openApp)
        discord.argument = "Discord"
        discord.requiresLeftFist = true
        var terminal = GestureTemplate(name: "Left fist + T: Terminal", action: .openApp)
        terminal.argument = "Terminal"
        terminal.requiresLeftFist = true
        terminal.isASLTReference = true
        return [arm, start, finish, cancel, discord, terminal]
    }()
    var wisprToggleShortcut = "fn+space"
    var wisprCancelShortcut = "escape"
    var selectedCameraID = ""
}

extension AppSettings {
    private enum CodingKeys: String, CodingKey {
        case gestures, wisprToggleShortcut, wisprCancelShortcut, selectedCameraID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        gestures = try values.decode([GestureTemplate].self, forKey: .gestures)
        wisprToggleShortcut = try values.decode(String.self, forKey: .wisprToggleShortcut)
        wisprCancelShortcut = try values.decode(String.self, forKey: .wisprCancelShortcut)
        selectedCameraID = try values.decodeIfPresent(String.self, forKey: .selectedCameraID) ?? ""
    }
}

@MainActor final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published private(set) var tracking = false
    @Published private(set) var armed = false
    @Published private(set) var handSeen = false
    @Published private(set) var status = "Stopped"
    @Published private(set) var trainingID: UUID?
    @Published private(set) var trainingCountdown = 0
    @Published private(set) var recording = false
    @Published private(set) var skeletons: [HandSkeleton] = []
    @Published private(set) var cameraImageSize = CGSize(width: 4, height: 3)
    @Published private(set) var cameraOptions: [CameraOption] = []

    private let camera = CameraService()
    var previewSession: AVCaptureSession { camera.previewSession }
    private var recent: [[Double]] = []
    private var recordingFrames: [[Double]] = []
    private var lastMatchAt = Date.distantPast
    private var lastMatchPose: [Double]?
    private var aslTHoldStart: Date?
    private var wisprActive = false
    private let settingsURL: URL

    init() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentBending", isDirectory: true)
        settingsURL = directory.appendingPathComponent("settings.json")
        settings = (try? Data(contentsOf: settingsURL)).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        cameraOptions = CameraService.availableCameras()
        camera.selectDevice(settings.selectedCameraID)
        camera.onFrame = { [weak self] sample, skeletons, imageSize in
            guard let self, self.tracking else { return }
            self.skeletons = skeletons
            if self.cameraImageSize != imageSize { self.cameraImageSize = imageSize }
            self.receive(sample)
        }
        camera.onError = { [weak self] error in self?.status = error }
    }

    func start() {
        guard !tracking else { return }
        tracking = true
        status = "Starting camera…"
        camera.start()
    }

    func stop() {
        camera.stop()
        tracking = false
        armed = false
        recording = false
        trainingID = nil
        recent.removeAll()
        aslTHoldStart = nil
        handSeen = false
        skeletons = []
        status = "Stopped"
    }

    func toggleTracking() { tracking ? stop() : start() }

    func refreshCameras() { cameraOptions = CameraService.availableCameras() }

    func selectCamera(_ id: String) {
        settings.selectedCameraID = id
        save()
        skeletons = []
        status = tracking ? "Switching camera…" : "Camera selected"
        camera.selectDevice(id)
    }

    func toggleArmed() {
        guard tracking else { return }
        armed.toggle()
        recent.removeAll()
        status = armed ? "Armed" : "Watching, disarmed"
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(settings)
            try data.write(to: settingsURL, options: .atomic)
        } catch { status = "Could not save settings: \(error.localizedDescription)" }
    }

    func addGesture() {
        settings.gestures.append(GestureTemplate(name: "New gesture", action: .shortcut))
        save()
    }

    func removeGesture(_ id: UUID) {
        settings.gestures.removeAll { $0.id == id }
        if trainingID == id { trainingID = nil; recording = false }
        save()
    }

    func train(_ id: UUID) {
        guard tracking, !recording, trainingCountdown == 0 else {
            status = "Start tracking before recording a gesture."
            return
        }
        armed = false
        trainingID = id
        trainingCountdown = 3
        status = "Get ready: 3"
        countDown()
    }

    private func countDown() {
        guard trainingID != nil, tracking else { trainingCountdown = 0; return }
        if trainingCountdown == 0 {
            recordingFrames.removeAll()
            recording = true
            status = "Perform the gesture now…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.finishRecording() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.trainingID != nil else { return }
            self.trainingCountdown -= 1
            self.status = self.trainingCountdown > 0 ? "Get ready: \(self.trainingCountdown)" : "Recording…"
            self.countDown()
        }
    }

    private func finishRecording() {
        guard recording, let id = trainingID else { return }
        recording = false
        trainingID = nil
        guard recordingFrames.count >= 8,
              let index = settings.gestures.firstIndex(where: { $0.id == id }) else {
            status = "Not enough clear hand frames. Try again."
            return
        }
        settings.gestures[index].examples.append(GestureMatcher.resample(recordingFrames))
        save()
        status = "Saved sample \(settings.gestures[index].examples.count). Record three samples for best results."
    }

    private func receive(_ sample: HandSample?) {
        guard tracking else { return }
        if status == "Starting camera…" || status == "Switching camera…" {
            status = armed ? "Armed" : "Watching, disarmed"
        }
        handSeen = sample != nil
        guard let sample else {
            recent.removeAll()
            lastMatchPose = nil
            aslTHoldStart = nil
            if recording { recordingFrames.removeAll() }
            return
        }
        if let lastMatchPose, GestureMatcher.poseDistance(lastMatchPose, sample.features) > 0.35 {
            self.lastMatchPose = nil
        }
        if recording {
            recordingFrames.append(sample.features)
            return
        }
        guard trainingID == nil else { return }
        recent.append(sample.features)
        if recent.count > 30 { recent.removeFirst() }
        let rightHand = skeletons.first(where: { $0.handedness == "Right" }) ?? skeletons.first
        let tFeedback = ASLTCoach.evaluate(rightHand)
        let looksLikeT = tFeedback.fingersCurled && tFeedback.thumbInGap
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        if armed && sample.leftFist && looksLikeT && lastMatchPose == nil,
           let genericT = settings.gestures.first(where: {
               $0.isASLTReference && $0.examples.count < 3 &&
               ($0.appFilter.isEmpty || $0.appFilter.localizedCaseInsensitiveCompare(appName) == .orderedSame)
           }) {
            if let start = aslTHoldStart, Date().timeIntervalSince(start) >= 0.8 {
                aslTHoldStart = nil
                lastMatchAt = Date()
                lastMatchPose = sample.features
                recent.removeAll()
                run(genericT)
                return
            }
            if aslTHoldStart == nil { aslTHoldStart = Date() }
        } else {
            aslTHoldStart = nil
        }
        guard recent.count >= 18, lastMatchPose == nil,
              Date().timeIntervalSince(lastMatchAt) > 1.25 else { return }
        let window = Array(recent.suffix(24))
        let eligible = settings.gestures.filter { armed || $0.action == .toggleArm }
        guard let gesture = GestureMatcher.bestMatch(window, templates: eligible, leftFist: sample.leftFist, app: appName, aslTMatch: looksLikeT) else { return }
        lastMatchAt = Date()
        lastMatchPose = sample.features
        recent.removeAll()
        run(gesture)
    }

    private func run(_ gesture: GestureTemplate) {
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
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", name]
            do { try process.run(); status = "Opening \(name)" }
            catch { status = "Could not open \(name): \(error.localizedDescription)" }
        case .shortcut:
            if sendShortcut(gesture.argument) { status = "Ran \(gesture.name)" }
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
