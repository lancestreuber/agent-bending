import AVFoundation
import AppKit
import SwiftUI

final class PreviewView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.videoGravity = .resizeAspect
        layer?.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
        setUnmirrored()
    }

    func setUnmirrored() {
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }
    func updateNSView(_ view: PreviewView, context: Context) { view.setUnmirrored() }
}

struct SkeletonOverlay: View {
    let skeletons: [HandSkeleton]
    let imageSize: CGSize

    private static let edges: [(Int, Int)] = [
        (0, 1), (1, 2), (2, 3), (3, 4),
        (0, 5), (5, 6), (6, 7), (7, 8),
        (0, 9), (9, 10), (10, 11), (11, 12),
        (0, 13), (13, 14), (14, 15), (15, 16),
        (0, 17), (17, 18), (18, 19), (19, 20),
        (5, 9), (9, 13), (13, 17)
    ]

    var body: some View {
        Canvas { context, size in
            guard imageSize.width > 0, imageSize.height > 0 else { return }
            let scale = min(size.width / imageSize.width, size.height / imageSize.height)
            let display = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let offset = CGPoint(x: (size.width - display.width) / 2, y: (size.height - display.height) / 2)
            func position(_ point: CGPoint) -> CGPoint {
                CGPoint(x: offset.x + point.x * display.width,
                        y: offset.y + (1 - point.y) * display.height)
            }
            for hand in skeletons {
                let color: Color = hand.handedness == "Left" ? .yellow : .cyan
                for (start, end) in Self.edges {
                    guard let a = hand.points[start], let b = hand.points[end] else { continue }
                    var path = Path()
                    path.move(to: position(a))
                    path.addLine(to: position(b))
                    context.stroke(path, with: .color(color), lineWidth: 2.5)
                }
                for point in hand.points.compactMap({ $0 }) {
                    let location = position(point)
                    context.fill(Path(ellipseIn: CGRect(x: location.x - 3.5, y: location.y - 3.5, width: 7, height: 7)),
                                 with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
