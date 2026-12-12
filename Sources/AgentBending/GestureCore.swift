import Foundation

struct HandSample: Codable {
    let features: [Double]
    let leftFist: Bool
}

struct GestureTemplate: Codable, Identifiable {
    var id = UUID()
    var name: String
    var action: GestureAction
    var argument: String = ""
    var appFilter: String = ""
    var requiresLeftFist: Bool = false
    var threshold: Double = 0.24
    var examples: [[[Double]]] = []
}

enum GestureAction: String, Codable, CaseIterable, Identifiable {
    case toggleArm = "Arm / disarm"
    case wisprStart = "Wispr: start"
    case wisprFinish = "Wispr: finish"
    case wisprCancel = "Wispr: cancel"
    case openApp = "Open app"
    case shortcut = "Keyboard shortcut"

    var id: String { rawValue }
}

enum GestureMatcher {
    static func poseDistance(_ lhs: [Double], _ rhs: [Double]) -> Double {
        guard lhs.count == rhs.count, lhs.count >= 4 else { return .infinity }
        let size = lhs.count - 2
        let sum = zip(lhs.prefix(size), rhs.prefix(size)).reduce(0.0) { total, pair in
            let delta = pair.0 - pair.1
            return total + delta * delta
        }
        return sqrt(sum / Double(size))
    }

    static func resample(_ sequence: [[Double]], count: Int = 12) -> [[Double]] {
        guard !sequence.isEmpty else { return [] }
        let origin = Array(sequence[0].suffix(2))
        let normalized = sequence.map { frame -> [Double] in
            guard frame.count >= 4, origin.count == 2 else { return frame }
            var result = frame
            result[result.count - 2] = (frame[frame.count - 2] - origin[0]) * 4
            result[result.count - 1] = (frame[frame.count - 1] - origin[1]) * 4
            return result
        }
        guard sequence.count > 1 else { return Array(repeating: normalized[0], count: count) }
        return (0..<count).map { index in
            let position = Double(index) * Double(normalized.count - 1) / Double(count - 1)
            let lower = Int(position)
            let upper = min(lower + 1, normalized.count - 1)
            let fraction = position - Double(lower)
            return zip(normalized[lower], normalized[upper]).map { $0 + ($1 - $0) * fraction }
        }
    }

    static func distance(_ lhs: [[Double]], _ rhs: [[Double]]) -> Double {
        let a = resample(lhs)
        let b = resample(rhs)
        guard a.count == b.count, let width = a.first?.count, width > 0,
              a.allSatisfy({ $0.count == width }), b.allSatisfy({ $0.count == width }) else {
            return .infinity
        }
        var sum = 0.0
        for (left, right) in zip(a, b) {
            for (x, y) in zip(left, right) {
                let delta = x - y
                sum += delta * delta
            }
        }
        return sqrt(sum / Double(a.count * width))
    }

    static func bestMatch(_ sequence: [[Double]], templates: [GestureTemplate], leftFist: Bool, app: String) -> GestureTemplate? {
        let candidates = templates.compactMap { template -> (GestureTemplate, Double)? in
            guard template.examples.count >= 3,
                  !template.requiresLeftFist || leftFist,
                  template.appFilter.isEmpty || template.appFilter.localizedCaseInsensitiveCompare(app) == .orderedSame else { return nil }
            let score = template.examples.map { distance(sequence, $0) }.min() ?? .infinity
            return score <= template.threshold ? (template, score) : nil
        }
        return candidates.min(by: { $0.1 < $1.1 })?.0
    }
}
