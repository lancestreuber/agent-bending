import Foundation
import CoreGraphics

struct HandSkeleton {
    let points: [CGPoint?]
    let handedness: String
}

struct HandSample: Codable {
    let features: [Double]
    let leftFeatures: [Double]?
    let leftFist: Bool

    func combinedFeatures(twoHands: Bool) -> [Double]? {
        if twoHands {
            guard let leftFeatures else { return nil }
            return features + leftFeatures
        }
        return features
    }
}

struct GestureTemplate: Codable, Identifiable {
    var id = UUID()
    var name: String
    var action: GestureAction
    var argument: String = ""
    var appFilter: String = ""
    var requiresLeftFist: Bool = false
    var requiresTwoHands: Bool = false
    var isASLTReference: Bool = false
    var motion: GestureMotion = .automatic
    var threshold: Double = 0.18
    var examples: [[[Double]]] = []
}

extension GestureTemplate {
    private enum CodingKeys: String, CodingKey {
        case id, name, action, argument, appFilter, requiresLeftFist, requiresTwoHands, isASLTReference, motion, threshold, examples
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        action = try values.decode(GestureAction.self, forKey: .action)
        argument = try values.decode(String.self, forKey: .argument)
        appFilter = try values.decode(String.self, forKey: .appFilter)
        requiresLeftFist = try values.decode(Bool.self, forKey: .requiresLeftFist)
        requiresTwoHands = try values.decodeIfPresent(Bool.self, forKey: .requiresTwoHands) ?? requiresLeftFist
        isASLTReference = try values.decodeIfPresent(Bool.self, forKey: .isASLTReference) ?? false
        motion = try values.decodeIfPresent(GestureMotion.self, forKey: .motion) ?? .automatic
        threshold = try values.decode(Double.self, forKey: .threshold)
        examples = try values.decode([[[Double]]].self, forKey: .examples)
    }
}

enum GestureMotion: String, Codable, CaseIterable, Identifiable {
    case automatic = "Auto"
    case hold = "Hold"
    case movement = "Movement"

    var id: String { rawValue }
}

enum GestureAction: String, Codable, CaseIterable, Identifiable {
    case toggleArm = "Arm / disarm"
    case wisprStart = "Wispr: start"
    case wisprFinish = "Wispr: finish"
    case wisprCancel = "Wispr: cancel"
    case openApp = "Open app"
    case shortcut = "Keyboard shortcut"
    case browser = "Browser command"
    case herdr = "Herdr command"

    var id: String { rawValue }
}

enum GestureIndicator {
    case red
    case yellow
    case green
}

enum GestureMatcher {
    static func isDynamic(_ template: GestureTemplate) -> Bool {
        switch template.motion {
        case .hold: return false
        case .movement: return true
        case .automatic:
            guard !template.examples.isEmpty else { return false }
            let distances = template.examples.map(motionMagnitude).sorted()
            return distances[distances.count / 2] >= 0.5
        }
    }

    static func motionMagnitude(_ sequence: [[Double]]) -> Double {
        guard let first = sequence.first, first.count >= 44 else { return 0 }
        let wrist = first.count == 88 ? 42 : first.count - 2
        return sequence.reduce(0.0) { maximum, frame in
            guard frame.count == first.count else { return maximum }
            let travel = hypot(frame[wrist] - first[wrist], frame[wrist + 1] - first[wrist + 1])
            let pose = poseDistance(first, frame)
            return max(maximum, travel, pose)
        }
    }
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
            if frame.count == 88 && sequence[0].count == 88 {
                result[42] = (frame[42] - sequence[0][42]) * 4
                result[43] = (frame[43] - sequence[0][43]) * 4
            }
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

    private static func scored(_ samples: [HandSample], templates: [GestureTemplate], app: String, aslTMatch: Bool, minimumExamples: Int, ignoreAppFilter: Bool) -> [(GestureTemplate, Double)] {
        templates.compactMap { template -> (GestureTemplate, Double)? in
            let twoHands = template.requiresTwoHands || template.requiresLeftFist
            guard template.examples.count >= minimumExamples,
                  samples.count >= 18,
                  (!twoHands || samples.allSatisfy({ $0.leftFeatures != nil })),
                  (!template.requiresLeftFist || samples.allSatisfy(\.leftFist)),
                  (!template.isASLTReference || aslTMatch),
                  ignoreAppFilter || template.appFilter.isEmpty || template.appFilter.localizedCaseInsensitiveCompare(app) == .orderedSame else { return nil }
            let sequence = samples.compactMap { $0.combinedFeatures(twoHands: twoHands) }
            let scores = template.examples.map { distance(sequence, $0) }.sorted()
            let score = scores[min(2, scores.count - 1)]
            return (template, score)
        }
    }

    private static func winner(_ scores: [(GestureTemplate, Double)]) -> GestureTemplate? {
        let ranked = scores
            .filter { $0.1 <= $0.0.threshold }
            .sorted { $0.1 < $1.1 }
        guard let winner = ranked.first else { return nil }
        if ranked.count > 1 && ranked[1].1 - winner.1 < 0.03 { return nil }
        return winner.0
    }

    static func bestMatch(_ samples: [HandSample], templates: [GestureTemplate], app: String, aslTMatch: Bool = true) -> GestureTemplate? {
        winner(scored(samples, templates: templates, app: app, aslTMatch: aslTMatch, minimumExamples: 5, ignoreAppFilter: false))
    }

    static func indicators(_ samples: [HandSample], templates: [GestureTemplate], app: String, aslTMatch: Bool = true, ignoreAppFilter: Bool = false) -> [UUID: GestureIndicator] {
        var result = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, GestureIndicator.red) })
        let scores = scored(samples, templates: templates, app: app, aslTMatch: aslTMatch, minimumExamples: 1, ignoreAppFilter: ignoreAppFilter)
        for (template, score) in scores where score <= template.threshold + 0.06 {
            result[template.id] = .yellow
        }
        if let match = winner(scores) {
            result[match.id] = .green
        }
        return result
    }
}
