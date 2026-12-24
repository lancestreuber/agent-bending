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
    var rightVisible = true
    var rightFist = false

    func features(for hand: GestureHand) -> [Double]? {
        hand == .right ? (rightVisible ? features : nil) : leftFeatures
    }

    func otherHandVisible(primary: GestureHand) -> Bool { primary == .right ? leftFeatures != nil : rightVisible }
    func otherHandFist(primary: GestureHand) -> Bool { primary == .right ? leftFist : rightFist }
}

struct HandDetection {
    let wrist: CGPoint
    let reportedHand: GestureHand?
}

struct HandIdentityTracker {
    private var previous: [GestureHand: CGPoint] = [:]
    private var missingFrames: [GestureHand: Int] = [:]

    mutating func reset() {
        previous = [:]
        missingFrames = [:]
    }

    mutating func assign(_ detections: [HandDetection]) -> [GestureHand: Int] {
        let candidates = Array(detections.prefix(2))
        var result: [GestureHand: Int] = [:]
        if candidates.count == 2 {
            let firstRight = cost(candidates[0], for: .right) + cost(candidates[1], for: .left)
            let secondRight = cost(candidates[1], for: .right) + cost(candidates[0], for: .left)
            result = firstRight <= secondRight ? [.right: 0, .left: 1] : [.right: 1, .left: 0]
        } else if let detection = candidates.first {
            let reported = detection.reportedHand
            let nearest = GestureHand.allCases.min {
                distance(detection.wrist, previous[$0]) < distance(detection.wrist, previous[$1])
            }
            let reportedDistance = reported.map { distance(detection.wrist, previous[$0]) } ?? .infinity
            if let nearest, distance(detection.wrist, previous[nearest]) < 0.18,
               (reported == nil || reported == nearest ||
                distance(detection.wrist, previous[nearest]) + 0.05 < reportedDistance) {
                result[nearest] = 0
            } else if let reported {
                result[reported] = 0
            }
        }
        for hand in GestureHand.allCases {
            if let index = result[hand] {
                previous[hand] = candidates[index].wrist
                missingFrames[hand] = 0
            } else {
                missingFrames[hand, default: 0] += 1
                if missingFrames[hand, default: 0] > 6 { previous[hand] = nil }
            }
        }
        return result
    }

    private func cost(_ detection: HandDetection, for hand: GestureHand) -> Double {
        let labelCost = detection.reportedHand == nil || detection.reportedHand == hand ? 0.0 : 0.18
        let positionCost = previous[hand].map { distance(detection.wrist, $0) * 2 } ?? 0
        let tieBreak = (hand == .right ? 1.0 : -1.0) * Double(detection.wrist.x) * 0.001
        return labelCost + positionCost + tieBreak
    }

    private func distance(_ point: CGPoint, _ previous: CGPoint?) -> Double {
        guard let previous else { return .infinity }
        return Double(hypot(point.x - previous.x, point.y - previous.y))
    }
}

enum GestureHand: String, Codable, CaseIterable, Identifiable {
    case right = "Right"
    case left = "Left"
    var id: String { rawValue }
}

struct GestureTemplate: Codable, Identifiable {
    var id = UUID()
    var name: String
    var action: GestureAction
    var argument: String = ""
    var appFilter: String = ""
    var requiresLeftFist: Bool = false
    var requiresTwoHands: Bool = false
    var primaryHand: GestureHand = .right
    var exampleHands: [GestureHand] = []
    var isASLTReference: Bool = false
    var motion: GestureMotion = .automatic
    var captureSeconds: Double = 2.0
    var threshold: Double = 0.18
    var speedFlexibility: Double = 0.7
    var examples: [[[Double]]] = []
}

extension GestureTemplate {
    private enum CodingKeys: String, CodingKey {
        case id, name, action, argument, appFilter, requiresLeftFist, requiresTwoHands, primaryHand, exampleHands, isASLTReference, motion, captureSeconds, threshold, speedFlexibility, examples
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
        primaryHand = try values.decodeIfPresent(GestureHand.self, forKey: .primaryHand) ?? .right
        exampleHands = try values.decodeIfPresent([GestureHand].self, forKey: .exampleHands) ?? []
        isASLTReference = try values.decodeIfPresent(Bool.self, forKey: .isASLTReference) ?? false
        motion = try values.decodeIfPresent(GestureMotion.self, forKey: .motion) ?? .automatic
        captureSeconds = try values.decodeIfPresent(Double.self, forKey: .captureSeconds) ?? 1.5
        threshold = try values.decode(Double.self, forKey: .threshold)
        speedFlexibility = try values.decodeIfPresent(Double.self, forKey: .speedFlexibility) ?? 0.7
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
    case typeText = "Type text"
    case runScript = "Custom script"
    case browser = "Browser command"
    case herdr = "Herdr command"

    var id: String { rawValue }
}

enum GestureIndicator {
    case red
    case yellow
    case green
}

struct GestureFocusGate {
    private(set) var blocked: Set<UUID> = []
    private var clearCounts: [UUID: Int] = [:]

    mutating func pause() {
        blocked = []
        clearCounts = [:]
    }

    mutating func resume(blocking visible: Set<UUID>) {
        blocked = visible
        clearCounts = [:]
    }

    mutating func update(_ indicators: [UUID: GestureIndicator]) -> Set<UUID> {
        var released: Set<UUID> = []
        for id in blocked {
            if indicators[id] == .green || indicators[id] == .yellow {
                clearCounts[id] = 0
            } else {
                clearCounts[id, default: 0] += 1
                if clearCounts[id, default: 0] >= 3 { released.insert(id) }
            }
        }
        blocked.subtract(released)
        for id in released { clearCounts.removeValue(forKey: id) }
        return released
    }

    func permits(_ gestureID: UUID) -> Bool { !blocked.contains(gestureID) }
}

struct GestureActivationGate {
    private var candidateID: UUID?
    private var candidateSince: Date?

    mutating func reset() {
        candidateID = nil
        candidateSince = nil
    }

    mutating func observe(_ template: GestureTemplate, at time: Date) -> Bool {
        if GestureMatcher.isDynamic(template) {
            reset()
            return true
        }
        if candidateID != template.id {
            candidateID = template.id
            candidateSince = time
            return false
        }
        guard let candidateSince, time.timeIntervalSince(candidateSince) >= 0.20 else { return false }
        reset()
        return true
    }
}

struct GestureRepeatGate {
    private var heldStaticID: UUID?
    private var heldStaticPose: [Double]?
    private var heldPrimaryHand: GestureHand = .right
    private var heldRequiresOtherHand = false
    private var heldRequiresOtherFist = false
    private var heldAfterMovement = false
    private var movementSettlesAt: Date?
    private var releaseFrames = 0
    private var lastMovementAt: [UUID: Date] = [:]

    mutating func reset() {
        heldStaticID = nil
        heldStaticPose = nil
        heldRequiresOtherHand = false
        heldRequiresOtherFist = false
        heldAfterMovement = false
        movementSettlesAt = nil
        releaseFrames = 0
        lastMovementAt = [:]
    }

    mutating func observe(_ sample: HandSample?, at time: Date = Date()) -> Bool {
        guard let heldStaticPose else { return false }
        let current = sample?.features(for: heldPrimaryHand)
        if heldAfterMovement, let current, let movementSettlesAt, time < movementSettlesAt {
            self.heldStaticPose = current
            releaseFrames = 0
            return false
        }
        let otherHandPresent = sample?.otherHandVisible(primary: heldPrimaryHand) ?? false
        let otherHandFist = sample?.otherHandFist(primary: heldPrimaryHand) ?? false
        if let current, GestureMatcher.poseDistance(heldStaticPose, current) <= 0.35,
           (!heldRequiresOtherHand || otherHandPresent),
           (!heldRequiresOtherFist || otherHandFist) {
            releaseFrames = 0
        } else {
            releaseFrames += 1
            if releaseFrames >= 6 {
                heldStaticID = nil
                self.heldStaticPose = nil
                heldAfterMovement = false
                movementSettlesAt = nil
                releaseFrames = 0
                return true
            }
        }
        return false
    }

    func permits(_ template: GestureTemplate, at time: Date) -> Bool {
        if GestureMatcher.isDynamic(template) {
            return time.timeIntervalSince(lastMovementAt[template.id] ?? .distantPast) >= 0.35
        }
        return heldStaticID != template.id && !(heldAfterMovement && heldPrimaryHand == template.primaryHand)
    }

    mutating func didTrigger(_ template: GestureTemplate, sample: HandSample, at time: Date) {
        if GestureMatcher.isDynamic(template) {
            lastMovementAt[template.id] = time
            heldStaticID = template.id
            heldStaticPose = sample.features(for: template.primaryHand)
            heldPrimaryHand = template.primaryHand
            heldRequiresOtherHand = false
            heldRequiresOtherFist = false
            heldAfterMovement = true
            movementSettlesAt = time.addingTimeInterval(0.5)
            releaseFrames = 0
        } else {
            heldStaticID = template.id
            heldPrimaryHand = template.primaryHand
            heldStaticPose = sample.features(for: template.primaryHand)
            heldRequiresOtherHand = template.requiresTwoHands || template.requiresLeftFist
            heldRequiresOtherFist = template.requiresLeftFist
            heldAfterMovement = false
            movementSettlesAt = nil
            releaseFrames = 0
        }
    }
}

enum GestureMatcher {
    static func compatibleExampleCount(_ template: GestureTemplate) -> Int { usableExamples(template).count }

    private static func usableExamples(_ template: GestureTemplate) -> [[[Double]]] {
        template.examples.enumerated().compactMap { index, example in
            guard let width = example.first?.count else { return nil }
            if width == 88 {
                return example.map { frame in
                    guard frame.count == 88 else { return [] }
                    return template.primaryHand == .right ? Array(frame.prefix(44)) : Array(frame.suffix(44))
                }
            }
            let recordedHand = index < template.exampleHands.count ? template.exampleHands[index] : .right
            return recordedHand == template.primaryHand ? example : nil
        }
    }

    static func isDynamic(_ template: GestureTemplate) -> Bool {
        switch template.motion {
        case .hold: return false
        case .movement: return true
        case .automatic:
            let distances = usableExamples(template).map(motionMagnitude).sorted()
            guard !distances.isEmpty else { return false }
            return distances[distances.count / 2] >= 0.3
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

    static func isHandMoving(_ samples: [HandSample], hand: GestureHand) -> Bool {
        guard samples.count >= 4,
              let first = samples[samples.count - 4].features(for: hand),
              let last = samples.last?.features(for: hand),
              first.count == last.count, first.count >= 44 else { return false }
        let wrist = first.count - 2
        let travel = hypot(last[wrist] - first[wrist], last[wrist + 1] - first[wrist + 1]) * 4
        return max(travel, poseDistance(first, last)) >= 0.10
    }

    static func movementRange(_ sequence: [[Double]], preferLatest: Bool, normalized: Bool = false) -> Range<Int>? {
        guard sequence.count >= 5, let first = sequence.first, first.count >= 4 else { return nil }
        let wrist = first.count == 88 ? 42 : first.count - 2
        var bursts: [(start: Int, end: Int, strength: Double)] = []
        for index in 1..<sequence.count {
            let previous = sequence[index - 1]
            let current = sequence[index]
            guard previous.count == first.count, current.count == first.count else { continue }
            let travel = hypot(current[wrist] - previous[wrist], current[wrist + 1] - previous[wrist + 1]) * (normalized ? 1 : 4)
            var activity = max(travel, poseDistance(previous, current))
            if !normalized && index >= 3 {
                let earlier = sequence[index - 3]
                if earlier.count == first.count {
                    let travelAcrossFrames = hypot(current[wrist] - earlier[wrist], current[wrist + 1] - earlier[wrist + 1]) * 4
                    activity = max(activity, travelAcrossFrames, poseDistance(earlier, current))
                }
            }
            guard activity >= (normalized ? 0.025 : 0.06) else { continue }
            if let last = bursts.indices.last, index - bursts[last].end <= 4 {
                bursts[last].end = index
                bursts[last].strength += activity
            } else {
                bursts.append((max(0, index - 1), index, activity))
            }
        }
        let meaningful = bursts.compactMap { burst -> (Range<Int>, Double)? in
            let range = burst.start..<min(sequence.count, burst.end + 1)
            guard range.count >= 4 else { return nil }
            let segment = Array(sequence[range])
            guard motionMagnitude(normalized ? segment : resample(segment)) >= 0.18 else { return nil }
            return (range, burst.strength)
        }
        return (preferLatest ? meaningful.last : meaningful.max(by: { $0.1 < $1.1 }))?.0
    }

    static func prepareExample(_ sequence: [[Double]], motion: GestureMotion) -> [[Double]]? {
        guard sequence.count >= (motion == .movement ? 8 : 4) else { return nil }
        if motion != .hold, let range = movementRange(sequence, preferLatest: false) {
            return resample(Array(sequence[range]))
        }
        guard motion != .movement else { return nil }
        return resample(Array(sequence.suffix(8)))
    }

    static func staticDistance(_ current: [[Double]], _ example: [[Double]]) -> Double {
        guard let width = current.first?.count, width >= 4,
              current.count >= 4, example.count >= 4,
              current.allSatisfy({ $0.count == width }), example.allSatisfy({ $0.count == width }) else { return .infinity }
        let live = Array(current.suffix(6))
        let saved = Array(example.suffix(6))
        let excluded: Set<Int> = width == 88 ? [42, 43, 86, 87] : [width - 2, width - 1]
        var sum = 0.0
        var count = 0
        for index in 0..<width where !excluded.contains(index) {
            let a = live.map { $0[index] }.sorted()
            let b = saved.map { $0[index] }.sorted()
            let difference = a[a.count / 2] - b[b.count / 2]
            sum += difference * difference
            count += 1
        }
        return count > 0 ? sqrt(sum / Double(count)) : .infinity
    }

    static func movementDistance(_ current: [[Double]], _ example: [[Double]], flexibility: Double = 0.7) -> Double {
        let live = resample(current)
        let saved = trimmedSavedMovement(example)
        guard live.count == saved.count, let width = live.first?.count,
              saved.allSatisfy({ $0.count == width }) else { return .infinity }
        // A partial path can have a deceptively small feature distance because
        // wrist coordinates occupy only two of the feature values.
        guard motionMagnitude(live) >= motionMagnitude(saved) * 0.72 else { return .infinity }
        let count = live.count
        let warp = Int((min(1, max(0, flexibility)) * 5).rounded())
        var costs = Array(repeating: Array(repeating: Double.infinity, count: count + 1), count: count + 1)
        var lengths = Array(repeating: Array(repeating: 0, count: count + 1), count: count + 1)
        costs[0][0] = 0
        for row in 1...count {
            for column in max(1, row - warp)...min(count, row + warp) {
                let difference = zip(live[row - 1], saved[column - 1]).reduce(0.0) { total, pair in
                    let delta = pair.0 - pair.1
                    return total + delta * delta
                }
                let previous = [(row - 1, column - 1), (row - 1, column), (row, column - 1)]
                    .min { costs[$0.0][$0.1] < costs[$1.0][$1.1] }!
                guard costs[previous.0][previous.1].isFinite else { continue }
                costs[row][column] = costs[previous.0][previous.1] + difference
                lengths[row][column] = lengths[previous.0][previous.1] + 1
            }
        }
        guard lengths[count][count] > 0 else { return .infinity }
        return sqrt(costs[count][count] / Double(lengths[count][count] * width))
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
        return interpolate(normalized, count: count)
    }

    private static func interpolate(_ sequence: [[Double]], count: Int) -> [[Double]] {
        guard let first = sequence.first else { return [] }
        guard sequence.count > 1 else { return Array(repeating: first, count: count) }
        return (0..<count).map { index in
            let position = Double(index) * Double(sequence.count - 1) / Double(count - 1)
            let lower = Int(position)
            let upper = min(lower + 1, sequence.count - 1)
            let fraction = position - Double(lower)
            return zip(sequence[lower], sequence[upper]).map { $0 + ($1 - $0) * fraction }
        }
    }

    private static func trimmedSavedMovement(_ example: [[Double]]) -> [[Double]] {
        guard let first = example.first else { return [] }
        let range = movementRange(example, preferLatest: false, normalized: true) ?? 0..<example.count
        var trimmed = Array(example[range])
        let wrists = first.count == 88 ? [42, 86] : [first.count - 2]
        for wrist in wrists where wrist >= 0 && wrist + 1 < first.count {
            let originX = trimmed[0][wrist]
            let originY = trimmed[0][wrist + 1]
            for index in trimmed.indices {
                trimmed[index][wrist] -= originX
                trimmed[index][wrist + 1] -= originY
            }
        }
        return interpolate(trimmed, count: 12)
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

    private static func scored(_ samples: [HandSample], templates: [GestureTemplate], app: String, minimumExamples: Int, ignoreAppFilter: Bool) -> [(GestureTemplate, Double)] {
        templates.compactMap { template -> (GestureTemplate, Double)? in
            let twoHands = template.requiresTwoHands || template.requiresLeftFist
            let dynamic = isDynamic(template)
            let history = Array(samples.suffix(dynamic ? 100 : 4))
            let range = dynamic ? movementRange(history.map { $0.features(for: template.primaryHand) ?? [] }, preferLatest: true) : nil
            let window = dynamic ? (range.map { Array(history[$0]) } ?? []) : history
            let examples = usableExamples(template)
            guard examples.count >= minimumExamples,
                  window.count >= 4,
                  window.allSatisfy({ $0.features(for: template.primaryHand) != nil }),
                  (!twoHands || window.allSatisfy({ $0.otherHandVisible(primary: template.primaryHand) })),
                  (!template.requiresLeftFist || window.allSatisfy({ $0.otherHandFist(primary: template.primaryHand) })),
                  ignoreAppFilter || template.appFilter.isEmpty || template.appFilter.localizedCaseInsensitiveCompare(app) == .orderedSame else { return nil }
            let sequence = window.compactMap { $0.features(for: template.primaryHand) }
            let scores = examples.map { example -> Double in
                return dynamic
                    ? movementDistance(sequence, example, flexibility: template.speedFlexibility)
                    : staticDistance(sequence, example)
            }.sorted()
            let score = scores[min(2, scores.count - 1)]
            return (template, score)
        }
    }

    private static func winner(_ scores: [(GestureTemplate, Double)]) -> GestureTemplate? {
        let ranked = scores
            .filter { $0.1 <= $0.0.threshold }
            .sorted { $0.1 < $1.1 }
        guard let winner = ranked.first else { return nil }
        let movements = ranked.filter { isDynamic($0.0) }
        if let movement = movements.first {
            if movements.count > 1 && movements[1].1 - movement.1 < 0.03 { return nil }
            return movement.0
        }
        if ranked.count > 1 && ranked[1].1 - winner.1 < 0.03 { return nil }
        return winner.0
    }

    static func bestMatch(_ samples: [HandSample], templates: [GestureTemplate], app: String) -> GestureTemplate? {
        winner(scored(samples, templates: templates, app: app, minimumExamples: 5, ignoreAppFilter: false))
    }

    static func indicators(_ samples: [HandSample], templates: [GestureTemplate], app: String, ignoreAppFilter: Bool = false) -> [UUID: GestureIndicator] {
        var result = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, GestureIndicator.red) })
        let scores = scored(samples, templates: templates, app: app, minimumExamples: 1, ignoreAppFilter: ignoreAppFilter)
        for (template, score) in scores where score <= template.threshold + 0.06 {
            result[template.id] = .yellow
        }
        if let match = winner(scores) {
            result[match.id] = .green
        }
        return result
    }
}
