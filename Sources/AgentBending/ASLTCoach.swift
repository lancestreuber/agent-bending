import CoreGraphics
import Foundation

struct ASLTFeedback {
    let handVisible: Bool
    let fingersCurled: Bool
    let thumbInGap: Bool

    var summary: String {
        if !handVisible { return "Show your right hand to check the T shape." }
        if !fingersCurled { return "Curl the fingers into a fist." }
        if !thumbInGap { return "Bring the thumb tip into view between the index and middle fingers." }
        return "The visible handshape is close to T. Check the reference too."
    }
}

enum ASLTCoach {
    static func evaluate(_ skeleton: HandSkeleton?) -> ASLTFeedback {
        guard let skeleton, skeleton.points.count == 21,
              let wrist = skeleton.points[0],
              let index = skeleton.points[5],
              let middle = skeleton.points[9],
              let thumb = skeleton.points[4] else {
            return ASLTFeedback(handVisible: false, fingersCurled: false, thumbInGap: false)
        }
        let knuckles = [5, 9, 13, 17]
        let tips = [8, 12, 16, 20]
        let fingersCurled = zip(knuckles, tips).allSatisfy { knuckle, tip in
            guard let base = skeleton.points[knuckle], let end = skeleton.points[tip] else { return false }
            return distance(end, wrist) <= distance(base, wrist) * 1.45
        }
        let gap = CGPoint(x: middle.x - index.x, y: middle.y - index.y)
        let lengthSquared = gap.x * gap.x + gap.y * gap.y
        let palm = distance(wrist, middle)
        guard lengthSquared > 0.000001, palm > 0.02 else {
            return ASLTFeedback(handVisible: true, fingersCurled: fingersCurled, thumbInGap: false)
        }
        let thumbOffset = CGPoint(x: thumb.x - index.x, y: thumb.y - index.y)
        let position = (thumbOffset.x * gap.x + thumbOffset.y * gap.y) / lengthSquared
        let nearest = CGPoint(x: index.x + gap.x * position, y: index.y + gap.y * position)
        let thumbInGap = position >= -0.1 && position <= 1.1 && distance(thumb, nearest) < palm * 0.85
        return ASLTFeedback(handVisible: true, fingersCurled: fingersCurled, thumbInGap: thumbInGap)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
