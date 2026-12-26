/// Output channels, independent of which physical side is being touched.
public enum PadEdge: String, Sendable, CaseIterable {
    case left, right, keyboard, microphone, clipboard, tracks, rewrite, tileX, tileY, pairX, pairY, tabs, pages, editor, zoom
    public var isLevel: Bool { self == .left || self == .right || self == .keyboard }
    public var locksDirection: Bool {
        self == .tileX || self == .tileY || self == .pairX || self == .pairY || self == .rewrite
    }
}

public enum Side: String, Sendable, CaseIterable {
    case left, right, top, bottom

    public var defaultTarget: PadEdge? {
        switch self {
        case .left: .left
        case .right: .right
        case .top, .bottom: nil
        }
    }

    fileprivate var horizontal: Bool { self == .top || self == .bottom }
}

public struct EdgeSetting: Equatable, Sendable {
    public var target: PadEdge?
    public var gain: Double {
        didSet { gain = Self.clamp(gain) }
    }
    public var inverted: Bool
    public var signedGain: Double { inverted ? -gain : gain }

    public init(target: PadEdge?, gain: Double = 1, inverted: Bool = false) {
        self.target = target
        self.gain = Self.clamp(gain)
        self.inverted = inverted
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(2, max(0.4, value)) : 1
    }
}

fileprivate struct EdgeRoute: Sendable {
    let side: Side
    let target: PadEdge

    var rightVolume: Bool { side == .right && target == .right }
}

// Physical coordinates arrive as Float, preferences as Double. Include the
// same boundary on both sides even after the sensor's last-bit rounding.
private let coordinateTolerance = Double(Float.ulpOfOne)

public struct Options: Sendable, Equatable {
    public var width: Double {
        didSet { width = Self.clampWidth(width) }
    }
    private var settings: [Side: EdgeSetting]

    public init(width: Double = 0.045, gain: Double = 1, left: Bool = true, right: Bool = true,
                top: PadEdge? = nil, bottom: PadEdge? = nil) {
        self.width = Self.clampWidth(width)
        settings = [
            .left: EdgeSetting(target: left ? .left : nil, gain: gain),
            .right: EdgeSetting(target: right ? .right : nil, gain: gain),
            .top: EdgeSetting(target: top, gain: gain),
            .bottom: EdgeSetting(target: bottom, gain: gain)
        ]
    }

    private static func clampWidth(_ value: Double) -> Double {
        value.isFinite ? min(0.10, max(0.02, value)) : 0.045
    }

    public subscript(_ side: Side) -> EdgeSetting {
        get { settings[side] ?? EdgeSetting(target: side.defaultTarget) }
        set { settings[side] = newValue }
    }

    /// Ask at contact down, before movement. A shared corner initially
    /// prefers the vertical channel until the swipe direction is known.
    public func firstControl(x: Double, y: Double) -> PadEdge? {
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        let horizontal = horizontalRoute(y)
        return verticalRoute(x, overlap: horizontal != nil)?.target ?? horizontal?.target
    }

    private func route(_ side: Side) -> EdgeRoute? {
        self[side].target.map { EdgeRoute(side: side, target: $0) }
    }

    // A small landing allowance for the finger pad. Keep narrow custom
    // widths narrow and never expand into a top or bottom assignment.
    public var rightVolumeWidth: Double { min(0.10, width + min(width / 3, 0.015)) }

    fileprivate func verticalRoute(_ x: Double, overlap: Bool) -> EdgeRoute? {
        if x <= width + coordinateTolerance { return route(.left) }
        let start = !overlap && self[.right].target == .right ? rightVolumeWidth : width
        if 1 - x <= start + coordinateTolerance { return route(.right) }
        return nil
    }

    fileprivate func horizontalRoute(_ y: Double) -> EdgeRoute? {
        if 1 - y <= width + coordinateTolerance { return route(.top) }
        if y <= width + coordinateTolerance { return route(.bottom) }
        return nil
    }
}

/// Position is normalized on the physical trackpad, with y increasing upward.
public struct Sample: Sendable {
    public var sideFingers: SideFingers = .one
    public var second: Finger?
    public var count: Int
    public var path: Int
    public var x: Double
    public var y: Double
    public var time: Double
    public var dragging: Bool
    public var allowEdgeStart = true
    public var activeBand: ActiveBand = .all
    public var precise = false

    public init(count: Int, path: Int, x: Double, y: Double, time: Double, dragging: Bool = false) {
        self.count = count
        self.path = path
        self.x = x
        self.y = y
        self.time = time
        self.dragging = dragging
    }
}

public enum Motion: Equatable, Sendable {
    case none
    case armed(PadEdge)
    case begin(PadEdge, Double)
    case step(PadEdge, Double)
    case command(PadEdge, EdgeDirection)
    case end
}

/// A new stroke must start at an enabled edge. Once disqualified, a stroke
/// cannot be re-armed by moving back into the band or lifting just one finger.
public struct Recognizer: Sendable {
    private struct Stroke: Sendable {
        var route: EdgeRoute
        var alternate: EdgeRoute?
        let start: Sample
        var previous: Sample
        var delivered: Double?
        var outsideSince: Double?
        var gate: DirectionGate?

        func along(_ p: Sample) -> Double { route.side.horizontal ? p.x : p.y }
        func across(_ p: Sample) -> Double { route.side.horizontal ? p.y : p.x }
    }

    // A staggered landing in two-finger mode waits without acquiring the
    // pointer or reporting a tracking edge until both fingers are present.
    private var pendingFirst: Sample?
    private var stack: Stacked?
    private var stroke: Stroke?
    private var blocked = false
    public init() {}

    // A video appearing or disappearing changes the horizontal assignment
    // only. Keep an existing vertical level and retire any corner alternative
    // so the same contact can never become a tab, clipboard or video action.
    mutating func retainVerticalLevel() -> Bool {
        guard var current = stroke, !current.route.side.horizontal, current.route.target.isLevel else {
            return false
        }
        current.alternate = nil
        stroke = current
        return true
    }

    public mutating func cancel() -> Motion {
        let hadStroke = stroke != nil
        stroke = nil
        stack = nil
        pendingFirst = nil
        blocked = true
        return hadStroke ? .end : .none
    }

    public mutating func feed(_ input: Sample, options: Options) -> Motion {
        var p = input
        if p.count == 0 {
            let result = cancel()
            blocked = false
            return result
        }
        guard !blocked else { return .none }
        guard !p.dragging, p.time.isFinite else { return cancel() }
        if let first = pendingFirst {
            guard p.sideFingers == .two, p.allowEdgeStart, p.time >= first.time,
                  p.time - first.time <= 0.12 else { return cancel() }
            if p.count == 1 {
                guard p.path == first.path, abs(p.y - first.y) < 0.035,
                      abs(p.x - first.x) < 0.035 else { return cancel() }
                return .none
            }
        }
        if p.count == 2 {
            guard p.sideFingers != .one, let pair = Stacked(p, width: options.width, continuing: stack != nil) else { return cancel() }
            if let stack {
                let committed = stroke?.delivered != nil || stroke?.gate?.direction != nil
                guard pair.follows(stack, committed: committed) else { return cancel() }
            } else {
                // Fingers often land on adjacent frames. Rebase at the midpoint
                // only before the single touch has delivered any command.
                if let first = pendingFirst {
                    guard pair.includes(first) else { return cancel() }
                    pendingFirst = nil
                }
                if let s = stroke {
                    let fromOverlap = p.sideFingers == .two && s.route.side.horizontal &&
                        options.verticalRoute(s.start.x, overlap: true)?.side == pair.side
                    guard p.allowEdgeStart, p.activeBand.includes(pair.midpoint(p).y),
                          options[pair.side].target != nil,
                          fromOverlap || (s.route.side == pair.side && options[pair.side].target == s.route.target),
                          s.delivered == nil, s.gate?.direction == nil,
                          p.time >= s.previous.time, p.time - s.start.time <= 0.12,
                          pair.includes(s.start) else { return cancel() }
                    stroke = nil
                }
                stack = pair
            }
            p = pair.midpoint(p)
        } else {
            guard p.count == 1, stack == nil, (0...1).contains(p.x), (0...1).contains(p.y) else { return cancel() }
        }
        guard var s = stroke else {
            guard p.allowEdgeStart else { return cancel() }
            let horizontal = stack == nil ? options.horizontalRoute(p.y) : nil
            let requiresPair = p.sideFingers == .two && stack == nil
            if requiresPair && horizontal == nil {
                guard options.verticalRoute(p.x, overlap: true) != nil else { return cancel() }
                pendingFirst = p
                return .none
            }
            let vertical = !requiresPair && p.activeBand.includes(p.y)
                ? options.verticalRoute(p.x, overlap: horizontal != nil) : nil
            guard let route = vertical ?? horizontal else { return cancel() }
            stroke = Stroke(route: route, alternate: vertical == nil ? nil : horizontal,
                            start: p, previous: p)
            return .armed(route.target)
        }

        let dt = p.time - s.previous.time
        guard s.start.path == p.path, dt >= 0, dt < 0.35 else { return cancel() }

        // Starting in an overlap arms both axes. Lateral drift that would
        // disqualify one axis commits to the other, even before activation.
        let driftLimit = 0.027
        let volumeDrift = 0.040
        if let alternate = s.alternate {
            let dx = abs(p.x - s.start.x), dy = abs(p.y - s.start.y)
            if s.route.rightVolume && dx <= volumeDrift + coordinateTolerance && dy >= 0.028 && dy > dx * 1.6 {
                s.alternate = nil
            } else if dx >= driftLimit {
                s.route = alternate
                s.alternate = nil
            } else if dy >= driftLimit {
                s.alternate = nil
            }
        }
        // Resolve gain and direction by physical side even if both axes have
        // the same target. A remap must never transfer the old baseline.
        let setting = options[s.route.side]
        guard setting.target == s.route.target else { return cancel() }
        let origin = s.across(s.start)
        let distance = origin < 0.5 ? s.across(p) : 1 - s.across(p)
        let position = s.along(p)
        guard abs(position - s.along(s.previous)) < 0.24 else { return cancel() }
        s.previous = p
        let reach = min(0.135, options.width + 0.060)
        if s.route.rightVolume && s.delivered != nil {
            // Once vertical intent is clear, allow the natural inward arc of
            // a swipe. A brief excursion pauses writes but keeps the guard.
            if let since = s.outsideSince, p.time - since > 0.050 { return cancel() }
            if distance > reach + coordinateTolerance {
                guard distance <= reach + 0.020 + coordinateTolerance else { return cancel() }
                if s.outsideSince == nil { s.outsideSince = p.time }
                stroke = s
                return .none
            }
            if s.outsideSince != nil {
                // Discard travel outside the band, including the return frame.
                s.outsideSince = nil
                s.delivered = position
                stroke = s
                return .none
            }
        } else if distance > (s.route.rightVolume ? reach : options.width + 0.035) + coordinateTolerance {
            return cancel()
        }
        if !s.route.target.isLevel {
            guard s.alternate == nil else { stroke = s; return .none }
            let origin = s.along(s.start)
            let sign = setting.inverted ? -1.0 : 1.0
            if s.gate?.direction == nil {
                let lateral = abs(s.across(p) - s.across(s.start))
                guard lateral < driftLimit else { return cancel() }
                guard abs(position - origin) > lateral * 1.6 else { stroke = s; return .none }
                s.gate = DirectionGate(start: sign * origin)
            }
            let result = s.gate?.update(position: sign * position, once: s.route.target.locksDirection)
            stroke = s
            if let result { return .command(s.route.target, result) }
            return .none
        }
        let sensitivity = setting.signedGain * (p.precise ? 0.25 : 1)
        guard let delivered = s.delivered else {
            let travel = position - s.along(s.start)
            let drift = abs(s.across(p) - origin)
            if s.route.rightVolume {
                guard drift <= volumeDrift + coordinateTolerance else { return cancel() }
            } else if drift >= driftLimit {
                return cancel()
            }
            guard abs(travel) >= 0.028, abs(travel) > 1.6 * drift else {
                stroke = s
                return .none
            }
            // Charge only the travel beyond the dead zone.
            let delta = travel < 0 ? travel + 0.028 : travel - 0.028
            s.delivered = position
            stroke = s
            return .begin(s.route.target, delta * sensitivity)
        }
        let delta = position - delivered
        guard abs(delta) >= 0.0025 else {
            stroke = s
            return .none
        }
        s.delivered = position
        stroke = s
        return .step(s.route.target, delta * sensitivity)
    }
}

/// Keep sub-percent changes between frames, but do not accumulate travel past
/// the end stops. Reversing direction responds immediately at either limit.
public struct Level: Sendable {
    public let edge: PadEdge
    public private(set) var value: Double
    public init?(edge: PadEdge, value: Double) {
        guard edge.isLevel, (0...1).contains(value) else { return nil }
        self.edge = edge
        self.value = value
    }
    public mutating func move(by amount: Double) {
        guard amount.isFinite else { return }
        // Never brighten a display that is already below the floor on a downstroke.
        let lower = edge == .left ? min(value, 0.05) : 0
        value = min(1, max(lower, value + amount))
        if edge == .left && value > lower && value < 0.05 { value = 0.05 }
    }
}
