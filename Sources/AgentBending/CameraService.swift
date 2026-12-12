import AVFoundation
import Vision
import Foundation

struct CameraOption: Identifiable {
    let id: String
    let name: String
}

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((HandSample?, [HandSkeleton], CGSize) -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    var previewSession: AVCaptureSession { session }
    private let captureQueue = DispatchQueue(label: "agentbending.capture")
    private var lastFrame = 0.0
    private var active = false
    private var selectedDeviceID = ""

    private static func discoverDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        ).devices
    }

    static func availableCameras() -> [CameraOption] {
        discoverDevices().map { CameraOption(id: $0.uniqueID, name: $0.localizedName) }
    }

    func selectDevice(_ id: String) {
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.selectedDeviceID = id
            if self.session.isRunning {
                self.active = false
                self.session.stopRunning()
                self.configureAndStart()
            }
        }
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.configureAndStart() }
                else { self?.report("Camera access was not granted.") }
            }
        default: report("Enable Camera access for Agent Bending in System Settings.")
        }
    }

    func stop() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.active = false
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configureAndStart() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { return }
            self.session.beginConfiguration()
            self.session.inputs.forEach { self.session.removeInput($0) }
            self.session.outputs.forEach { self.session.removeOutput($0) }
            let chosen = self.selectedDeviceID.isEmpty ? nil : Self.discoverDevices().first(where: { $0.uniqueID == self.selectedDeviceID })
            guard let camera = chosen ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                self.report("No usable camera was found.")
                return
            }
            self.session.addInput(input)
            if self.session.canSetSessionPreset(.hd1280x720) {
                self.session.sessionPreset = .hd1280x720
            } else {
                self.session.sessionPreset = .high
            }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: self.captureQueue)
            guard self.session.canAddOutput(output) else {
                self.session.commitConfiguration()
                self.report("Could not read camera frames.")
                return
            }
            self.session.addOutput(output)
            self.session.commitConfiguration()
            self.active = true
            self.session.startRunning()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard active else { return }
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastFrame >= 0.05 else { return }
        lastFrame = now
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        do {
            try VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform([request])
            let hands = request.results ?? []
            let right = hands.first(where: { $0.chirality == .right }) ?? hands.first
            let left = hands.first(where: { $0.chirality == .left && $0 !== right })
            let fist = left.map(Self.isFist) ?? false
            let sample = right.flatMap { Self.makeSample($0, leftFist: fist) }
            let skeletons = hands.map(Self.makeSkeleton)
            let imageSize = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
            DispatchQueue.main.async { [weak self] in self?.onFrame?(sample, skeletons, imageSize) }
        } catch {
            report("Hand tracking failed: \(error.localizedDescription)")
        }
    }

    private static let joints: [VNHumanHandPoseObservation.JointName] = [
        .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip
    ]

    private static func makeSkeleton(_ hand: VNHumanHandPoseObservation) -> HandSkeleton {
        HandSkeleton(
            points: joints.map { joint in
                guard let point = try? hand.recognizedPoint(joint), point.confidence >= 0.2 else { return nil }
                return point.location
            },
            handedness: hand.chirality == .left ? "Left" : hand.chirality == .right ? "Right" : "Hand"
        )
    }

    private static func makeSample(_ hand: VNHumanHandPoseObservation, leftFist: Bool) -> HandSample? {
        guard let points = try? joints.map({ try hand.recognizedPoint($0) }),
              points.allSatisfy({ $0.confidence >= 0.25 }) else { return nil }
        let wrist = points[0].location
        let middle = points[9].location
        let scale = max(0.04, hypot(middle.x - wrist.x, middle.y - wrist.y))
        let features = points.flatMap { point in
            [Double((point.location.x - wrist.x) / scale), Double((point.location.y - wrist.y) / scale)]
        } + [Double(wrist.x), Double(wrist.y)]
        return HandSample(features: features, leftFist: leftFist)
    }

    private static func isFist(_ hand: VNHumanHandPoseObservation) -> Bool {
        guard let wrist = try? hand.recognizedPoint(.wrist),
              let middle = try? hand.recognizedPoint(.middleMCP) else { return false }
        let palm = hypot(middle.location.x - wrist.location.x, middle.location.y - wrist.location.y)
        guard palm > 0.02 else { return false }
        let tips: [VNHumanHandPoseObservation.JointName] = [.indexTip, .middleTip, .ringTip, .littleTip]
        let closeCount = tips.compactMap { try? hand.recognizedPoint($0) }.filter {
            hypot($0.location.x - wrist.location.x, $0.location.y - wrist.location.y) < palm * 1.35
        }.count
        return closeCount >= 3
    }

    private func report(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.onError?(message) }
    }
}
