public enum ActiveBand: String, CaseIterable, Sendable {
    case all, lowerThree, lowerHalf, lowerQuarter, upperThree, upperHalf, upperQuarter

    public func includes(_ y: Double) -> Bool {
        guard (0...1).contains(y) else { return false }
        switch self {
        case .all: return true
        case .lowerThree: return y <= 0.75
        case .lowerHalf: return y <= 0.5
        case .lowerQuarter: return y <= 0.25
        case .upperThree: return y >= 0.25
        case .upperHalf: return y >= 0.5
        case .upperQuarter: return y >= 0.75
        }
    }
}

public enum SideFingers: String, CaseIterable, Sendable {
    case one, two, both
}

public struct Feel: Equatable, Sendable {
    public var band: ActiveBand = .all
    public var precision = false
    public var sideFingers: SideFingers = .one
    public var gated = false
    public var haptics = true
    public var micMarker = true
    public var mouse = false
    public var external = false
    public var linkedCorners = false
    public var nativeHUD = true
    public var devices: Int32 { (external ? 1 : 0) | (mouse ? 2 : 0) }
    public init(values: [String: Any] = [:]) {
        band = ActiveBand(rawValue: values["band"] as? String ?? "") ?? .all
        precision = values["precision"] as? Bool ?? false
        // Preserve the previous switch: enabled accepted both kinds of swipe.
        if let stored = values["sideFingers"] as? String {
            sideFingers = SideFingers(rawValue: stored) ?? .one
        } else {
            sideFingers = values["stackedEdges"] as? Bool == true ? .both : .one
        }
        gated = values["gated"] as? Bool ?? false
        haptics = values["haptics"] as? Bool ?? true
        micMarker = values["micMarker"] as? Bool ?? true
        mouse = values["mouse"] as? Bool ?? false
        external = values["external"] as? Bool ?? false
        linkedCorners = values["linkedCorners"] as? Bool ?? false
        nativeHUD = values["nativeHUD"] as? Bool ?? true
    }
    public var values: [String: Any] {
        ["band": band.rawValue, "sideFingers": sideFingers.rawValue, "precision": precision, "gated": gated, "haptics": haptics,
         "micMarker": micMarker, "mouse": mouse, "external": external,
         "linkedCorners": linkedCorners, "nativeHUD": nativeHUD]
    }

    public func corners(_ settings: CornerOptions, edgeWidth: Double) -> CornerOptions {
        linkedCorners ? CornerOptions(width: edgeWidth + 0.05, interval: settings.interval) : settings
    }
}

public enum EdgeDirection: Sendable { case positive, negative }

/// Measure a genuine change of direction from the furthest point reached.
/// Never retrigger from jitter at a boundary or a continued slide.
public struct DirectionGate: Sendable {
    public private(set) var direction: EdgeDirection?
    private var reference: Double
    public init(start: Double) { reference = start }
    public mutating func update(position: Double, once: Bool) -> EdgeDirection? {
        guard position.isFinite, reference.isFinite else { return nil }
        if direction != nil && once { return nil }
        if direction == .positive { reference = max(reference, position) }
        if direction == .negative { reference = min(reference, position) }
        let distance = position - reference
        guard abs(distance) >= 0.10 - Double(Float.ulpOfOne) else { return nil }
        direction = distance > 0 ? .positive : .negative
        reference = position
        return direction
    }
}
