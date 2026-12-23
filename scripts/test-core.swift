import Foundation

@main struct GestureCoreChecks {
    static func main() {
        let frames = [[0.0, 0.0], [0.5, 0.5], [1.0, 1.0]]
        let sampled = GestureMatcher.resample(frames)
        precondition(sampled.count == 12 && sampled.first == [0, 0] && sampled.last == [1, 1])

        var template = GestureTemplate(name: "Next tab", action: .shortcut)
        let right = [0.0, 0.0, 0.3, 0.4]
        let left = [0.0, 0.0, 0.7, 0.4]
        let twoHands = Array(repeating: HandSample(features: right, leftFeatures: left, leftFist: true), count: 24)
        template.examples = Array(repeating: twoHands.map { $0.features + $0.leftFeatures! }, count: 5)
        template.requiresLeftFist = true
        template.requiresTwoHands = true
        template.appFilter = "Brave Browser"
        let oneHand = Array(repeating: HandSample(features: right, leftFeatures: nil, leftFist: false), count: 24)
        let relaxedLeft = Array(repeating: HandSample(features: right, leftFeatures: left, leftFist: false), count: 24)
        var lateFist = relaxedLeft
        lateFist[23] = HandSample(features: right, leftFeatures: left, leftFist: true)
        var missingSecondHand = twoHands
        missingSecondHand[20] = HandSample(features: right, leftFeatures: nil, leftFist: false)
        precondition(GestureMatcher.bestMatch(oneHand, templates: [template], app: "Brave Browser") == nil)
        precondition(GestureMatcher.bestMatch(relaxedLeft, templates: [template], app: "Brave Browser") == nil)
        precondition(GestureMatcher.bestMatch(lateFist, templates: [template], app: "Brave Browser") == nil)
        precondition(GestureMatcher.bestMatch(missingSecondHand, templates: [template], app: "Brave Browser") == nil)
        precondition(GestureMatcher.indicators(missingSecondHand, templates: [template], app: "Brave Browser")[template.id] == .red)
        precondition(GestureMatcher.bestMatch(twoHands, templates: [template], app: "Herdr") == nil)
        precondition(GestureMatcher.indicators(twoHands, templates: [template], app: "Herdr", ignoreAppFilter: true)[template.id] == .green)
        precondition(GestureMatcher.bestMatch(twoHands, templates: [template], app: "Brave Browser") != nil)
        template.isASLTReference = true
        let restored = try! JSONDecoder().decode(GestureTemplate.self, from: JSONEncoder().encode(template))
        precondition(restored.isASLTReference)
        precondition(GestureMatcher.bestMatch(twoHands, templates: [restored], app: "Brave Browser") != nil)
        precondition(GestureMatcher.bestMatch(twoHands, templates: [template, template], app: "Brave Browser") == nil)
        var solo = GestureTemplate(name: "Solo", action: .shortcut)
        precondition(GestureMatcher.indicators(oneHand, templates: [solo], app: "Brave Browser")[solo.id] == .red)
        solo.examples = [oneHand.map(\.features)]
        precondition(GestureMatcher.indicators(oneHand, templates: [solo], app: "Brave Browser")[solo.id] == .green)
        precondition(GestureMatcher.bestMatch(oneHand, templates: [solo], app: "Brave Browser") == nil)
        solo.examples = Array(repeating: oneHand.map(\.features), count: 4)
        precondition(GestureMatcher.bestMatch(oneHand, templates: [solo], app: "Brave Browser") == nil)
        solo.examples.append(oneHand.map(\.features))
        precondition(GestureMatcher.bestMatch(oneHand, templates: [solo], app: "Brave Browser") != nil)
        precondition(GestureMatcher.indicators(oneHand, templates: [solo], app: "Brave Browser")[solo.id] == .green)
        let nearHand = Array(repeating: HandSample(features: [0.21, 0.21, 0.3, 0.4], leftFeatures: nil, leftFist: false), count: 24)
        precondition(GestureMatcher.bestMatch(nearHand, templates: [solo], app: "Brave Browser") == nil)
        precondition(GestureMatcher.indicators(nearHand, templates: [solo], app: "Brave Browser")[solo.id] == .yellow)
        precondition(GestureMatcher.indicators(twoHands, templates: [solo], app: "Brave Browser")[solo.id] == .green)
        precondition(GestureMatcher.bestMatch(twoHands, templates: [solo], app: "Brave Browser") != nil)
        let far = Array(repeating: [5.0, 5.0, 0.3, 0.4], count: 24)
        solo.examples = [oneHand.map(\.features), oneHand.map(\.features), far, far, far]
        precondition(GestureMatcher.bestMatch(oneHand, templates: [solo], app: "Brave Browser") == nil)

        let swipeRight = [[0.0, 0.0, 0.2, 0.5], [0.0, 0.0, 0.4, 0.5]]
        let swipeLeft = [[0.0, 0.0, 0.4, 0.5], [0.0, 0.0, 0.2, 0.5]]
        precondition(GestureMatcher.distance(swipeRight, swipeLeft) > 0.2)

        let stationary = Array(repeating: Array(repeating: 0.0, count: 44), count: 12)
        var moving = stationary
        for index in moving.indices { moving[index][42] = Double(index) * 0.1 }
        var motionTemplate = GestureTemplate(name: "Swipe", action: .shortcut)
        motionTemplate.examples = [moving]
        precondition(GestureMatcher.isDynamic(motionTemplate))
        motionTemplate.examples = [stationary]
        precondition(!GestureMatcher.isDynamic(motionTemplate))
        motionTemplate.motion = .movement
        precondition(GestureMatcher.isDynamic(motionTemplate))
        motionTemplate.motion = .hold
        precondition(!GestureMatcher.isDynamic(motionTemplate))
        precondition(try! JSONDecoder().decode(GestureTemplate.self, from: JSONEncoder().encode(motionTemplate)).motion == .hold)

        var repeatGate = GestureRepeatGate()
        let started = Date()
        precondition(repeatGate.permits(solo, at: started))
        repeatGate.didTrigger(solo, sample: oneHand[0], at: started)
        for _ in 0..<100 {
            precondition(!repeatGate.observe(oneHand[0]))
            precondition(!repeatGate.permits(solo, at: started.addingTimeInterval(10)))
        }
        let released = HandSample(features: [1, 1, 0.3, 0.4], leftFeatures: nil, leftFist: false)
        for _ in 0..<5 { precondition(!repeatGate.observe(released)) }
        precondition(repeatGate.observe(released))
        precondition(repeatGate.permits(solo, at: started.addingTimeInterval(10)))
        motionTemplate.motion = .movement
        repeatGate.didTrigger(motionTemplate, sample: oneHand[0], at: started)
        precondition(!repeatGate.permits(motionTemplate, at: started.addingTimeInterval(0.2)))
        precondition(repeatGate.permits(motionTemplate, at: started.addingTimeInterval(0.5)))

        var activationGate = GestureActivationGate()
        precondition(!activationGate.observe(solo, at: started))
        precondition(!activationGate.observe(solo, at: started.addingTimeInterval(0.10)))
        activationGate.reset() // The hand passed through this shape while opening.
        precondition(!activationGate.observe(solo, at: started.addingTimeInterval(0.15)))
        precondition(!activationGate.observe(solo, at: started.addingTimeInterval(0.30)))
        precondition(activationGate.observe(solo, at: started.addingTimeInterval(0.36)))
        precondition(activationGate.observe(motionTemplate, at: started))

        var focusGate = GestureFocusGate()
        focusGate.resume(blocking: [solo.id])
        precondition(!focusGate.permits(solo.id))
        precondition(focusGate.permits(template.id))
        precondition(focusGate.update([solo.id: .green]).isEmpty)
        precondition(focusGate.update([solo.id: .yellow]).isEmpty)
        precondition(!focusGate.permits(solo.id))
        precondition(focusGate.update([solo.id: .red]).isEmpty)
        precondition(focusGate.update([solo.id: .red]).isEmpty)
        precondition(focusGate.update([solo.id: .red]) == [solo.id])
        precondition(focusGate.permits(solo.id))
        focusGate.resume(blocking: [solo.id])
        focusGate.pause()
        precondition(focusGate.permits(solo.id))

        var shortMotion = GestureTemplate(name: "Short swipe", action: .shortcut)
        shortMotion.motion = .movement
        func movingFrame(_ position: Double) -> [Double] {
            var features = Array(repeating: 0.0, count: 44)
            features[42] = position
            return features
        }
        let recordedMotion = Array(repeating: movingFrame(0), count: 6)
            + (0..<9).map { movingFrame(Double($0) * 0.275 / 8) }
            + Array(repeating: movingFrame(0.275), count: 7)
        let preparedMotion = GestureMatcher.prepareExample(recordedMotion, motion: .movement)!
        shortMotion.examples = Array(repeating: preparedMotion, count: 5)
        let quickFrames = Array(repeating: movingFrame(0), count: 3)
            + (0..<7).map { movingFrame(Double($0) * 0.275 / 6) }
            + Array(repeating: movingFrame(0.275), count: 5)
        let quickSamples = quickFrames.map { HandSample(features: $0, leftFeatures: nil, leftFist: false) }
        precondition(GestureMatcher.movementRange(quickFrames, preferLatest: true) != nil)
        precondition(GestureMatcher.bestMatch(quickSamples, templates: [shortMotion], app: "Brave Browser") != nil)
        let movingOnly = (0..<7).map { movingFrame(Double($0) * 0.275 / 6) }
        let movingOnlySamples = movingOnly.map { HandSample(features: $0, leftFeatures: nil, leftFist: false) }
        precondition(GestureMatcher.bestMatch(movingOnlySamples, templates: [shortMotion], app: "Brave Browser") != nil)
        precondition(GestureMatcher.bestMatch(Array(movingOnlySamples.prefix(4)), templates: [shortMotion], app: "Brave Browser") == nil)
        let continuingMotion = movingOnly + [0.32, 0.365, 0.41].map(movingFrame)
        let continuingSamples = continuingMotion.map { HandSample(features: $0, leftFeatures: nil, leftFist: false) }
        precondition(GestureMatcher.bestMatch(continuingSamples, templates: [shortMotion], app: "Brave Browser") != nil)
        let slowFrames = Array(repeating: movingFrame(0), count: 3)
            + (0..<31).map { movingFrame(Double($0) * 0.275 / 30) }
            + Array(repeating: movingFrame(0.275), count: 8)
        let slowSamples = slowFrames.map { HandSample(features: $0, leftFeatures: nil, leftFist: false) }
        precondition(GestureMatcher.movementRange(slowFrames, preferLatest: true) != nil)
        precondition(GestureMatcher.bestMatch(slowSamples, templates: [shortMotion], app: "Brave Browser") != nil)
        let fastFrames = Array(repeating: movingFrame(0), count: 3)
            + (0..<4).map { movingFrame(Double($0) * 0.275 / 3) }
            + Array(repeating: movingFrame(0.275), count: 5)
        let fastSamples = fastFrames.map { HandSample(features: $0, leftFeatures: nil, leftFist: false) }
        precondition(GestureMatcher.bestMatch(fastSamples, templates: [shortMotion], app: "Brave Browser") != nil)
        let oppositeFrames = slowFrames.map { frame -> HandSample in
            var opposite = frame
            opposite[42] = -frame[42]
            return HandSample(features: opposite, leftFeatures: nil, leftFist: false)
        }
        precondition(GestureMatcher.bestMatch(oppositeFrames, templates: [shortMotion], app: "Brave Browser") == nil)
        let unevenFrames = [0.0, 0.005, 0.01, 0.015, 0.02, 0.03, 0.07, 0.15, 0.22, 0.275].map(movingFrame)
        precondition(GestureMatcher.movementDistance(unevenFrames, preparedMotion, flexibility: 1)
                     < GestureMatcher.movementDistance(unevenFrames, preparedMotion, flexibility: 0))
        shortMotion.speedFlexibility = 0.2
        precondition(try! JSONDecoder().decode(GestureTemplate.self, from: JSONEncoder().encode(shortMotion)).speedFlexibility == 0.2)

        var held = GestureTemplate(name: "Open palm", action: .shortcut)
        held.motion = .hold
        let open = HandSample(features: [0.6, 0.6, 0.3, 0.4], leftFeatures: nil, leftFist: false)
        let heldRecording = Array(repeating: right, count: 5) + Array(repeating: open.features, count: 9)
        held.examples = Array(repeating: GestureMatcher.prepareExample(heldRecording, motion: .hold)!, count: 5)
        precondition(GestureMatcher.bestMatch(Array(repeating: open, count: 3), templates: [held], app: "Brave Browser") == nil)
        precondition(GestureMatcher.bestMatch(Array(repeating: open, count: 4), templates: [held], app: "Brave Browser") != nil)

        var points = Array<CGPoint?>(repeating: nil, count: 21)
        points[0] = CGPoint(x: 0.5, y: 0.2)
        points[4] = CGPoint(x: 0.47, y: 0.65)
        points[5] = CGPoint(x: 0.42, y: 0.6)
        points[9] = CGPoint(x: 0.52, y: 0.62)
        points[13] = CGPoint(x: 0.62, y: 0.6)
        points[17] = CGPoint(x: 0.72, y: 0.55)
        for index in [8, 12, 16, 20] { points[index] = CGPoint(x: 0.52, y: 0.48) }
        let reference = ASLTCoach.evaluate(HandSkeleton(points: points, handedness: "Right"))
        precondition(reference.fingersCurled && reference.thumbInGap)
        points[4] = CGPoint(x: 0.9, y: 0.65)
        precondition(!ASLTCoach.evaluate(HandSkeleton(points: points, handedness: "Right")).thumbInGap)
        print("Gesture core checks passed")
    }
}
