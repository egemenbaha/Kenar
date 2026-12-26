import EdgeCore

private final class SimulatedLevels: Controls {
    var writes: [Double] = []
    func read(_ edge: PadEdge) -> Reading? { Reading(device: 11, value: 0.5) }
    func apply(_ value: Double, edge: PadEdge, device: UInt32) -> Bool {
        precondition(device == 11)
        writes.append(value)
        return true
    }
}

@main struct StackedChecks {
    static func main() {
        var count = 0
        func check(_ ok: Bool, _ line: Int = #line) {
            precondition(ok, "Stacked swipe check failed at line \(line)")
            count += 1
        }
        let options = Options(width: 0.045, top: .tabs, bottom: .pages)
        func pair(_ x: Double, _ y: Double, dx: Double = 0, gap: Double = 0.22,
                  reverse: Bool = false, time: Double = 1.03) -> Sample {
            var p = Sample(count: 2, path: reverse ? 2 : 1, x: reverse ? x + dx : x,
                           y: reverse ? y + gap : y, time: time)
            p.sideFingers = .both
            p.second = Finger(path: reverse ? 1 : 2, x: reverse ? x : x + dx, y: reverse ? y : y + gap)
            return p
        }
        let lift = Sample(count: 0, path: 0, x: 0, y: 0, time: 1.15)
        for (x, target) in [(0.019, PadEdge.left), (0.979, .right)] {
            for sign in [1.0, -1.0] {
                var r = Recognizer()
                func send(_ sample: Sample) -> Motion { r.feed(sample, options: options) }
                check(send(pair(x, 0.4)) == .armed(target))
                check(send(pair(x, 0.4 + sign * 0.01)) == .none)
                guard case .begin(let edge, let delta) = send(pair(x, 0.4 + sign * 0.06, reverse: true))
                    else { fatalError("Pair never started") }
                check(edge == target && abs(delta - sign * 0.032) < 0.00001)
                guard case .step(_, let step) = send(pair(x, 0.4 + sign * 0.12)) else { fatalError() }
                check(abs(step - sign * 0.06) < 0.00001)
                let single = Sample(count: 1, path: 1, x: x, y: 0.4, time: 1.04)
                check(send(single) == .end && send(single) == .none)
                check(send(lift) == .none)
                check(send(single) == .armed(target))
                check(send(pair(x, 0.4, time: 1.09)) == .armed(target))
                check(send(pair(x, 0.4, time: 1.10)) == .none)
                check(send(lift) == .end)
                check(send(single) == .armed(target))
                check(send(pair(x, 0.4, time: 1.32)) == .end)
                _ = send(lift)
                check(send(pair(x, 0.4)) == .armed(target))
                var changed = pair(x, 0.45)
                changed.path = 17
                check(send(changed) == .end)
            }
        }
        var invalid = [pair(0.5, 0.3), pair(0.01, 0.4, dx: 0.12), pair(0.01, 0.3, gap: 0.02),
            pair(0.95, 0.3), pair(0.98, 0.4, dx: -0.07), pair(0.01, 0.3, gap: 0.66),
            pair(0.01, 0.3, dx: .nan), pair(0.01, 0.3, gap: .infinity)]
        var bad = pair(0.01, 0.4)
        bad.count = 3; invalid.append(bad)
        bad = pair(0.01, 0.4); bad.dragging = true; invalid.append(bad)
        bad = pair(0.01, 0.4); bad.allowEdgeStart = false; invalid.append(bad)
        bad = pair(0.01, 0.4); bad.activeBand = .lowerQuarter; invalid.append(bad)
        bad = pair(0.01, 0.4); bad.second = nil; invalid.append(bad)
        for p in invalid {
            var r = Recognizer()
            check(r.feed(p, options: options) == .none)
            check(r.feed(pair(0.01, 0.4), options: options) == .none)
        }
        var r = Recognizer()
        check(r.feed(pair(0.02, 0.2), options: options) == .armed(.left))
        check(r.feed(pair(0.02, 0.2, gap: 0.32), options: options) == .end)
        _ = r.feed(lift, options: options)
        check(r.feed(pair(0.01, 0.2), options: Options(left: false)) == .none)
        _ = r.feed(lift, options: options)
        var narrow = Options(width: 0.02, top: .tabs)
        narrow[.left] = EdgeSetting(target: .pages, inverted: true)
        check(r.feed(pair(0.025, 0.3), options: narrow) == .none)
        _ = r.feed(lift, options: options)
        check(r.feed(pair(0.01, 0.3), options: narrow) == .armed(.pages))
        check(r.feed(pair(0.01, 0.42), options: narrow) == .command(.pages, .negative))
        for side in [Side.left, .right] {
            for mode in [Mode.live, .practice] {
                for inverted in [true, false] {
                    for precise in [true, false] {
                        for sign in [1.0, -1.0] {
                            var layout = options
                            layout[side].inverted = inverted
                            var engine = Adjustment()
                            let controls = SimulatedLevels()
                            let x = side == .left ? 0.021 : 0.979
                            for i in 0...10 {
                                var p = pair(x, 0.4 + sign * Double(i) * 0.01, time: Double(i) / 120)
                                p.precise = precise
                                let event = engine.feed(p, options: layout, mode: mode, practice: [:], controls: controls)
                                if i < 3 { check(event == .idle) }
                                if i == 10 {
                                    guard case let .display(channel, val, _) = event else { fatalError() }
                                    let expected = 0.5 + sign * (inverted ? -1 : 1) * (precise ? 0.25 : 1.0) * 0.072
                                    check(abs(val.value - expected) < 1e-6 && channel == layout[side].target)
                                    check(controls.writes.isEmpty == (mode == .practice))
                                }
                            }
                            check(engine.feed(lift, options: layout, mode: mode, practice: [:], controls: controls) == .finished)
                        }
                    }
                }
            }
        }
        // Replay identical contacts through all modes. A leading single touch
        // in two-finger mode must not claim the pointer or move a level.
        for mode in SideFingers.allCases {
            for x in [0.02, 0.98] {
                for paired in [false, true] {
                    var engine = Adjustment()
                    let output = SimulatedLevels()
                    let enabled = paired ? mode != .one : mode != .two
                    func send(_ sample: Sample) -> Update {
                        var input = sample
                        input.sideFingers = mode
                        return engine.feed(input, options: options, mode: .live, practice: [:], controls: output)
                    }
                    func single(_ y: Double, time: Double = 1) -> Sample {
                        Sample(count: 1, path: 1, x: x, y: y, time: time)
                    }
                    check(send(single(0.4)) == .idle)
                    check((engine.tracking == nil) == (mode == .two))
                    if paired { _ = send(pair(x, 0.4)) }
                    _ = send(paired ? pair(x, 0.49, reverse: true) : single(0.49, time: 1.04))
                    check(engine.adjusting == enabled)
                    check(output.writes.count == (enabled ? 1 : 0))
                    if paired {
                        _ = send(single(0.6, time: 1.08))
                        check(engine.tracking == nil)
                        check(output.writes.count == (enabled ? 1 : 0))
                    }
                    _ = send(lift)
                    check(engine.tracking == nil)
                    _ = send(pair(x, 0.4))
                    _ = send(pair(x, 0.32))
                    check(engine.adjusting == (mode != .one))
                }
            }
            for (y, target) in [(0.01, PadEdge.pages), (0.99, .tabs)] {
                var horizontal = Recognizer()
                var p = Sample(count: 1, path: 1, x: 0.5, y: y, time: 1)
                p.sideFingers = mode
                check(horizontal.feed(p, options: options) == .armed(target))
                p.x += 0.13
                check(horizontal.feed(p, options: options) == .command(target, .positive))
            }
        }
        var pending = Recognizer()
        var single = Sample(count: 1, path: 1, x: 0.02, y: 0.4, time: 1)
        single.sideFingers = .two
        var late = pair(0.02, 0.4, time: 1.3)
        late.sideFingers = .two
        check(pending.feed(single, options: options) == .none)
        check(pending.feed(late, options: options) == .none)
        check(pending.feed(lift, options: options) == .none)
        single.x = 0.5
        check(pending.feed(single, options: options) == .none)
        late.time = 1.05
        check(pending.feed(late, options: options) == .none)
        check(pending.feed(lift, options: options) == .none)
        check(pending.feed(late, options: options) == .armed(.left))
        print("PASS · \(count) stacked edge checks")
    }
}
