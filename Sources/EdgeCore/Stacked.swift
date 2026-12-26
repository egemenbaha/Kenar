public struct Finger: Sendable {
    public let path: Int
    public let x, y: Double
    public init(path: Int, x: Double, y: Double) {
        self.path = path
        self.x = x
        self.y = y
    }
}

/// A pair is resolved in physical coordinates before the edge's action,
/// precision and inversion are applied. Never use a wider strip for a pair.
struct Stacked: Sendable {
    let lower, upper: Finger
    let side: Side
    var spacing: Double { upper.y - lower.y }

    init?(_ sample: Sample, width: Double, continuing: Bool) {
        guard sample.count == 2, let other = sample.second, sample.path != other.path,
              (0...1).contains(sample.x), (0...1).contains(sample.y),
              (0...1).contains(other.x), (0...1).contains(other.y) else { return nil }
        let primary = Finger(path: sample.path, x: sample.x, y: sample.y)
        (lower, upper) = primary.y < other.y ? (primary, other) : (other, primary)
        let limit = width + (continuing ? 0.025 : 0) + Double(Float.ulpOfOne)
        if max(lower.x, upper.x) <= limit { side = .left }
        else if min(lower.x, upper.x) >= 1 - limit { side = .right }
        else { return nil }
        guard (0.09...0.48).contains(spacing), abs(lower.x - upper.x) <= 0.045 else { return nil }
    }

    func follows(_ start: Self, committed: Bool) -> Bool {
        side == start.side && lower.path == start.lower.path && upper.path == start.upper.path &&
            abs(spacing - start.spacing) <= (committed ? 0.075 : 0.045)
    }

    func includes(_ first: Sample) -> Bool {
        let match = first.path == lower.path ? lower : upper
        return first.path == match.path && abs(first.y - match.y) < 0.035
    }

    func midpoint(_ sample: Sample) -> Sample {
        var result = sample
        result.x = (lower.x + upper.x) / 2
        result.y = (lower.y + upper.y) / 2
        result.path = lower.path
        return result
    }
}
