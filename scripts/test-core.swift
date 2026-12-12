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

        let swipeRight = [[0.0, 0.0, 0.2, 0.5], [0.0, 0.0, 0.4, 0.5]]
        let swipeLeft = [[0.0, 0.0, 0.4, 0.5], [0.0, 0.0, 0.2, 0.5]]
        precondition(GestureMatcher.distance(swipeRight, swipeLeft) > 0.2)
        print("Gesture core checks passed")
    }
}
