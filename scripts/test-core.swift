import Foundation

@main struct GestureCoreChecks {
    static func main() {
        let frames = [[0.0, 0.0], [0.5, 0.5], [1.0, 1.0]]
        let sampled = GestureMatcher.resample(frames)
        precondition(sampled.count == 12 && sampled.first == [0, 0] && sampled.last == [1, 1])

        var template = GestureTemplate(name: "Next tab", action: .shortcut)
        template.examples = Array(repeating: [[0, 0], [1, 1]], count: 3)
        template.requiresLeftFist = true
        template.appFilter = "Brave Browser"
        precondition(GestureMatcher.bestMatch(frames, templates: [template], leftFist: false, app: "Brave Browser") == nil)
        precondition(GestureMatcher.bestMatch(frames, templates: [template], leftFist: true, app: "Herdr") == nil)
        precondition(GestureMatcher.bestMatch(frames, templates: [template], leftFist: true, app: "Brave Browser") != nil)
        template.isASLTReference = true
        let restored = try! JSONDecoder().decode(GestureTemplate.self, from: JSONEncoder().encode(template))
        precondition(restored.isASLTReference)
        precondition(GestureMatcher.bestMatch(frames, templates: [restored], leftFist: true, app: "Brave Browser", aslTMatch: false) == nil)

        let swipeRight = [[0.0, 0.0, 0.2, 0.5], [0.0, 0.0, 0.4, 0.5]]
        let swipeLeft = [[0.0, 0.0, 0.4, 0.5], [0.0, 0.0, 0.2, 0.5]]
        precondition(GestureMatcher.distance(swipeRight, swipeLeft) > 0.2)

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
