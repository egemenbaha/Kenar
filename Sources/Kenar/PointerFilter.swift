import AppKit
import EdgeCore

/// This event tap is attached only to the main run loop. It handles pointer
/// movement and mouse button pairs. Magic Mouse scroll is suppressed only during a hold.
@MainActor final class PointerFilter {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var gate = PointerGate()
    private let pin = CursorPin()
    private var slide = false
    var suppressScroll = false
    var onFailure: (() -> Void)?

    private var now: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    var holding: Bool { gate.holding(at: now) }
    var installed: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    static func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true]
        if !AXIsProcessTrustedWithOptions(options as CFDictionary),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func install() -> Bool {
        guard AXIsProcessTrusted() else { remove(); return false }
        if installed { return true }
        remove()
        let kinds: [CGEventType] = [.mouseMoved, .scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseUp, .rightMouseUp, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let filter = Unmanaged<PointerFilter>.fromOpaque(context).takeUnretainedValue()
            let number: Int
            switch type {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged: number = 1
            case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
                number = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            default: number = 0
            }
            let momentum = type == .scrollWheel && event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            let drop = MainActor.assumeIsolated { filter.handle(type, button: number, momentum: momentum) }
            return drop ? nil : Unmanaged.passUnretained(event)
        }
        func makeTap(_ location: CGEventTapLocation) -> CFMachPort? {
            CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let tap = makeTap(.cghidEventTap) ?? makeTap(.cgSessionEventTap) else { return false }
        guard let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        port = tap
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return installed
    }

    private func handle(_ type: CGEventType, button: Int, momentum: Bool) -> Bool {
        let kind: PointerGate.Event
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            gate = PointerGate()
            pin.release()
            slide = false
            if type == .tapDisabledByTimeout, let port { CGEvent.tapEnable(tap: port, enable: true) }
            if !installed { onFailure?() }
            return false
        case .scrollWheel: return (suppressScroll && holding) || gate.suppressScroll(momentum: momentum, at: now)
        case .mouseMoved: kind = .move
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .down(button)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: kind = .up(button)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: kind = .drag(button)
        default: return false
        }
        guard gate.suppress(kind, at: now) else { return false }
        if holding {
            let press = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            pin.suppressed(press: press)
        }
        return true
    }

    func follow(_ sample: Sample, protect: Bool, confirmed: Bool, adjusting: Bool) -> CursorPin.Result? {
        gate.update(protect: protect, confirmed: confirmed, lifted: sample.count == 0, at: sample.time,
                    stackedSwipe: sample.count == 2 && sample.second != nil)
        if protect {
            pin.hold(frameTime: sample.time)
            slide = slide || adjusting
            return nil
        }
        let result = pin.release()
        defer { slide = false }
        return slide ? result : nil
    }

    func cancel() {
        gate.cancel()
        pin.release()
        slide = false
    }

    func remove() {
        cancel()
        gate = PointerGate()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }
}
