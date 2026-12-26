import AppKit
import Combine
import EdgeCore
import KenarDevice

private func capture(_ token: UInt64, _ count: Int32, _ path: Int32, _ x: Float,
                     _ y: Float, _ time: Double) {
    enqueue(token, count, path, x, y, time)
}

private func captureMouse(_ token: UInt64, _ count: Int32, _ path: Int32, _ x: Float,
                          _ y: Float, _ time: Double) {
    enqueue(token, count, path, x, y, time, mouse: true)
}

private func capturePair(_ token: UInt64, _ first: Int32, _ x: Float, _ y: Float,
                         _ second: Int32, _ x2: Float, _ y2: Float, _ time: Double) {
    enqueue(token, 2, first, x, y, time, second: Finger(path: Int(second), x: Double(x2), y: Double(y2)))
}

private func enqueue(_ token: UInt64, _ count: Int32, _ path: Int32, _ x: Float, _ y: Float,
                     _ time: Double, mouse: Bool = false, second: Finger? = nil) {
    // Only copy scalar data. The framework owns the contact buffer.
    DispatchQueue.main.async {
        guard let session = Session.listening, token == session.generation else { return }
        var sample = Sample(count: Int(count), path: Int(path), x: Double(x), y: Double(y),
                            time: time, dragging: NSEvent.pressedMouseButtons != 0)
        sample.sideFingers = mouse ? .one : session.feel.sideFingers
        if session.pointerReady && sample.sideFingers != .one { sample.second = second }
        session.accept(sample)
    }
}

private func captureScale(_ token: UInt64, _ count: Int32, _ path: Int32,
                          _ pressure: Float, _ time: Double) {
    DispatchQueue.main.async {
        Session.listening?.acceptScale(token, count: Int(count), path: Int(path),
                                       pressure: Double(pressure), time: time)
    }
}

private func captureForce(_ token: UInt64, _ value: Float, _ time: Double) {
    DispatchQueue.main.async {
        Session.listening?.acceptForce(token, value: Double(value), time: time)
    }
}

@MainActor final class Session: ObservableObject {
    static weak var listening: Session?
    private(set) var generation: UInt64 = 0

    @Published private(set) var mode: Mode = .practice
    @Published private(set) var connected = false
    @Published private(set) var receivedContact = false
    @Published private(set) var conflict = false
    @Published private(set) var problem: String?
    @Published private(set) var light: Double? = 0.62
    @Published private(set) var sound: Double? = 0.38
    @Published private(set) var muted = false
    @Published private(set) var keyboard: Double? = 0.54
    @Published private(set) var feel: Feel
    @Published private(set) var suspended = false
    @Published private(set) var mic: Microphone.State?
    @Published private(set) var devices: Int32 = 0
    @Published private(set) var rewriting = false
    private var rewriteTask: Task<Void, Never>?
    private var currentApp: NSRunningApplication?
    private var armedPID: pid_t?
    private var focusGuard = FocusGuard()
    private var foregroundPID: pid_t?
    private var hadContacts = false
    @Published private(set) var scaleOpen = false
    @Published private(set) var weighing = false
    @Published private(set) var scaleReading = ScaleReading()
    @Published private(set) var scaleNotice: String?
    private static var nextScaleID: UInt64 = 0
    private var scaleID: UInt64 = 0
    private var scaleMeter = ScaleMeter()
    @Published private(set) var objectMode = true
    @Published private(set) var objectPhase: DirectWeighing.Phase = .clear
    @Published private(set) var objectResult: Double?
    @Published private(set) var reference: MassReference?
    private var direct = DirectWeighing()
    private var scaleTimer: Task<Void, Never>?
    private var scaleStarted = 0.0
    private var lastScaleFrame = 0.0
    private var ignoreStartTouch = false
    private var demoGate: DirectionGate?
    private var lastDeviceCheck: Double = 0
    private var lastTouch: Double = 0
    private var haptics = HapticGate()
    var markedMic: Bool { connected && mode == .live && feel.micMarker && mic?.muted == true && mic?.running == true }
    var effectiveCorners: CornerOptions { feel.corners(cornerOptions, edgeWidth: options.width) }
    @Published private(set) var activeEdge: PadEdge?
    @Published private(set) var baseGestures: GestureSettings
    @Published private(set) var baseMappings: [Corner: CornerAction] = [:]
    @Published private(set) var profiles: [String: AppProfile] = [:]
    @Published private(set) var automatic = true
    @Published private(set) var focusedID: String?
    @Published private(set) var selectedID: String?
    @Published private(set) var editing = false
    @Published private(set) var previewPinned = false
    private static let profileKey = "appProfiles.v6"

    // Editor selection is independent of the frontmost target. Only practice
    // mode may preview another app's mapping, and it never sends a command.
    var activeProfile: AppProfile? { automatic ? focusedID.flatMap { profiles[$0] } : nil }
    var selectedProfile: AppProfile? { selectedID.flatMap { profiles[$0] } }
    var inputProfile: AppProfile? {
        mode == .practice && (editing || previewPinned) ? selectedProfile : activeProfile
    }
    var displayProfile: AppProfile? { editing ? selectedProfile : inputProfile }
    var inputGestures: GestureSettings { inputProfile?.gestures ?? baseGestures }
    var inputMappings: [Corner: CornerAction] { inputProfile?.mappings ?? baseMappings }
    var gestures: GestureSettings { displayProfile?.gestures ?? baseGestures }
    var mappings: [Corner: CornerAction] { displayProfile?.mappings ?? baseMappings }
    var profilesByName: [AppProfile] {
        profiles.values.sorted {
            let comparison = $0.displayName.localizedStandardCompare($1.displayName)
            return comparison == .orderedSame ? $0.bundleID < $1.bundleID : comparison == .orderedAscending
        }
    }
    var profileMuted: Bool { inputProfile?.enabled == false }
    var profileLabel: String { inputProfile?.displayName ?? "Shared layout" }
    private var touchTime: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    @Published private(set) var savedEdges: Options?
    var options: Options { gestures.edges }
    var cornerOptions: CornerOptions { gestures.corners }
    private static let settingsKey = "gestureSettings.v3"
    private static let savedKey = "savedEdges.v3"
    @Published private(set) var wantsPointer: Bool
    @Published private(set) var pointerReady = false
    @Published private(set) var showsHUD: Bool
    @Published private(set) var draggingDemo = false
    @Published private(set) var lastPin: CursorPin.Result?
    @Published private(set) var previewAction: String?
    @Published private(set) var trusted = AXIsProcessTrusted()
    private var cornerDetector = CornerDetector()
    let video: VideoControl
    private var timeline = Timeline()
    @Published private(set) var videoPanelOpen = false
    @Published private(set) var demoSeconds = 90
    @Published private(set) var demoBoost = false
    private var videoPreview: Bool { videoPanelOpen && foregroundPID == getpid() }
    private var videoAllowed: Bool {
        mode == .live && !profileMuted && !suspended && connected && !conflict && !sleeping &&
            pointerReady && wantsPointer && !scaleOpen && !choosingApp && !editing
    }
    var videoReady: Bool {
        guard videoAllowed, let route = video.route else { return false }
        return foregroundPID == route.pid
    }
    private var enabledCorners: Set<Corner> { Set(inputMappings.keys) }
    private var accessCheck: Task<Void, Never>?
    private var clearPreview: Task<Void, Never>?
    weak var panelWindow: NSWindow?
    var onOpen: (() -> Void)?
    private let defaults: UserDefaults
    private let outputs = MacControls()
    private var nextVolumeHUD = 0.0
    private var deferredVolumeHUD: Reading?
    private let windowMover = WindowMover()
    private var choosingApp = false
    var onShortcutHUD: ((String, String, Bool) -> Void)?
    private let pointer = PointerFilter()
    private var engine = Adjustment()
    private var previewValues: [PadEdge: Double] = [.left: 0.62, .right: 0.38, .keyboard: 0.54]
    private var sleeping = false
    private var visible = false
    private var lastFrame = 0.0
    private var retryNumber = 0
    private var messageID = 0
    private var verification: Task<Void, Never>?
    private var idleTimeout: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    var onStatus: (() -> Void)?
    var onHaptic: (() -> Void)?
    var onHUD: ((PadEdge, Reading?) -> Void)?
    var hideHUD: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        video = VideoControl(defaults: defaults)
        feel = Feel(values: defaults.dictionary(forKey: "feel.v5") ?? [:])
        defaults.register(defaults: ["edgeProtection": true, "showHUD": true])
        let existing = defaults.dictionary(forKey: Self.settingsKey)
        let configuration = GestureSettings(values: existing ?? defaults.dictionaryRepresentation())
        baseGestures = configuration
        profiles = AppProfile.decode(defaults.object(forKey: Self.profileKey))
        automatic = defaults.object(forKey: "autoProfiles.v6") as? Bool ?? true
        if existing == nil { defaults.set(configuration.values, forKey: Self.settingsKey) }
        if let saved = defaults.dictionary(forKey: Self.savedKey) {
            savedEdges = GestureSettings(values: saved).edges
        }
        wantsPointer = defaults.bool(forKey: "edgeProtection")
        showsHUD = defaults.bool(forKey: "showHUD")
        for corner in Corner.allCases {
            let action = CornerAction(storedValue: defaults.object(forKey: corner.rawValue))
            if action != .off {
                baseMappings[corner] = action
            }
        }
        windowMover.onCompletion = { [weak self] error in
            if let error { self?.shortcutError(error) }
        }
        video.allowed = { [weak self] in self?.videoAllowed == true }
        video.onRoute = { [weak self] in
            guard let self else { return }
            if self.hadContacts || self.timeline.tracking {
                if self.engine.retainVerticalLevel() {
                    // setRoute has already ended the video gesture. Do not
                    // release the cursor or drop the bound audio device.
                    _ = self.timeline.cancel()
                    self.cornerDetector.reset()
                } else {
                    self.invalidateInput()
                }
            }
            self.onStatus?()
        }
        video.onFeedback = { [weak self] symbol, title, failed in
            guard let self, self.videoReady else { return }
            if self.showsHUD { self.onShortcutHUD?(symbol, title, failed) }
        }
        pointer.onFailure = { [weak self] in
            self?.stopWeighing()
            self?.cancelStroke()
            self?.pointerReady = false
            self?.onStatus?()
        }
    }

    var needsProtection: Bool { wantsPointer && !pointerReady && mode != .paused && anyEdge && connected && !conflict }
    var listeningNow: Bool { mode == .live && anyEdge && !suspended && connected && !conflict && !sleeping && !needsProtection && !scaleOpen }
    private func hasActions(_ layout: GestureSettings, _ corners: [Corner: CornerAction]) -> Bool {
        Side.allCases.contains { layout.edges[$0].target != nil } || (wantsPointer && !corners.isEmpty)
    }
    var anyEdge: Bool { !profileMuted && hasActions(inputGestures, inputMappings) }
    // Keep an existing stream alive across app switches, even when the new app
    // is excluded. Its samples only keep the in-flight contact guard current.
    private var needsStream: Bool {
        scaleOpen || hasActions(baseGestures, baseMappings) ||
            profiles.values.contains { $0.enabled && hasActions($0.gestures, $0.mappings) }
    }
    func uses(_ control: PadEdge) -> Bool {
        Side.allCases.contains { options[$0].target == control }
    }

    private func invalidateInput() {
        focusGuard.switched(at: touchTime)
        cancelStroke(preserveClickTail: true)
        engine = Adjustment()
    }

    func recordActivation(_ app: NSRunningApplication?) {
        guard let app else { return }
        let pid = app.processIdentifier
        guard pid != foregroundPID else { return }
        if pid != getpid() { stopWeighing() }
        foregroundPID = pid
        video.focusChanged()
        let regular = app.activationPolicy == .regular && pid != getpid()
        if regular && app != currentApp {
            windowMover.previousApp = currentApp
            currentApp = app
        }
        // Keep the last external app visible while the user is in Kenar.
        // An unrelated helper without a regular bundle falls back to Common.
        focusApplication(pid == getpid() ? focusedID : (regular ? app.bundleIdentifier : nil))
    }

    func focusApplication(_ id: String?) {
        let lastMeasurement = lastPin
        invalidateInput()
        if focusedID == id { lastPin = lastMeasurement }
        focusedID = id
        onStatus?()
    }

    func installStarters(_ apps: [(String, String)]) {
        guard defaults.object(forKey: Self.profileKey) == nil else { return }
        // Do not change an existing top-edge assignment or revive a disabled setup.
        if baseGestures.edges[.top].target == nil, hasActions(baseGestures, baseMappings),
           wantsPointer {
            addStarters(apps, at: .top)
        }
        saveProfiles()
    }

    enum Placement: String, CaseIterable {
        case top = "Top edge", bottom = "Bottom edge", corners = "Bottom corners", copy = "Copy shared layout"
    }

    func addStarters(_ apps: [(String, String)], at placement: Placement) {
        var next = profiles
        for (id, name) in apps where next[id] == nil {
            let template = ProfileTemplate.suggested(for: id)
            guard template != .inherit, template != .disabled else { continue }
            let suggested = template.make(bundleID: id, name: name,
                                          gestures: baseGestures, mappings: baseMappings)
            guard let edge = suggested.gestures.edges[.top].target else { continue }
            var item = AppProfile(bundleID: id, name: name, gestures: baseGestures, mappings: baseMappings)
            switch placement {
            case .top: item = suggested
            case .bottom:
                item.gestures.edges[.bottom].target = edge
                item.gestures.edges[.bottom].inverted = false
            case .corners:
                item.mappings[.bottomLeft] = CornerAction.forEdge(edge, .negative)
                item.mappings[.bottomRight] = CornerAction.forEdge(edge, .positive)
            case .copy: break
            }
            if AppProfile.decode(AppProfile.encode([id: item]))[id] == item { next[id] = item }
        }
        guard next != profiles else { return }
        invalidateInput()
        profiles = next
        saveProfiles()
        layoutUpdated()
    }

    private func saveProfiles() {
        defaults.set(AppProfile.encode(profiles), forKey: Self.profileKey)
    }

    private func layoutUpdated() {
        if (connected && !needsStream) || (!connected && needsStream && (visible || mode == .live)) {
            restart()
        } else {
            if mode == .live && visible { syncReadings() }
            onStatus?()
        }
    }

    func setAutomatic(_ enabled: Bool) {
        guard enabled != automatic else { return }
        invalidateInput()
        automatic = enabled
        defaults.set(enabled, forKey: "autoProfiles.v6")
        previewPinned = false
        layoutUpdated()
    }

    func beginEditing(_ id: String?) {
        guard id == nil || id.flatMap({ profiles[$0] }) != nil else { return }
        invalidateInput()
        selectedID = id
        editing = true
        onStatus?()
    }

    func endEditing() {
        invalidateInput()
        if mode == .practice { previewPinned = true }
        editing = false
        onStatus?()
    }

    func followFrontmost() {
        invalidateInput()
        previewPinned = false
        onStatus?()
    }

    @discardableResult
    func addProfile(id: String, name: String, template: ProfileTemplate) -> Bool {
        guard profiles[id] == nil else { return false }
        let item = template.make(bundleID: id, name: name, gestures: baseGestures, mappings: baseMappings)
        guard AppProfile.decode(AppProfile.encode([id: item]))[id] == item else { return false }
        invalidateInput()
        profiles[id] = item
        saveProfiles()
        layoutUpdated()
        return true
    }

    func setProfileEnabled(_ id: String, enabled: Bool) {
        guard var profile = profiles[id], profile.enabled != enabled else { return }
        invalidateInput()
        profile.enabled = enabled
        profiles[id] = profile
        saveProfiles()
        layoutUpdated()
    }

    func removeProfile(_ id: String) {
        guard profiles[id] != nil else { return }
        invalidateInput()
        if selectedID == id { selectedID = nil; previewPinned = false }
        profiles.removeValue(forKey: id)
        saveProfiles()
        layoutUpdated()
    }

    private func writeLayout(_ layout: GestureSettings, mappings next: [Corner: CornerAction]) {
        invalidateInput()
        if var profile = displayProfile {
            profile.gestures = layout
            profile.mappings = next
            profiles[profile.bundleID] = profile
            saveProfiles()
        } else {
            if layout != baseGestures {
                baseGestures = layout
                defaults.set(layout.values, forKey: Self.settingsKey)
            }
            for corner in Corner.allCases where baseMappings[corner] != next[corner] {
                defaults.set((next[corner] ?? .off).storedValue, forKey: corner.rawValue)
            }
            baseMappings = next
        }
        layoutUpdated()
    }

    func changeFeel(_ key: WritableKeyPath<Feel, Bool>, to value: Bool) {
        let old = feel.devices
        cancelStroke()
        feel[keyPath: key] = value
        defaults.set(feel.values, forKey: "feel.v5")
        if old != feel.devices { restart() }
        else { onStatus?() }
    }

    func changeSideFingers(_ choice: SideFingers) {
        guard feel.sideFingers != choice else { return }
        feel.sideFingers = choice
        defaults.set(feel.values, forKey: "feel.v5")
        restart()
    }

    func changeBand(_ newBand: ActiveBand) {
        cancelStroke()
        feel.band = newBand
        defaults.set(feel.values, forKey: "feel.v5")
    }

    func resumeGestures(fromCorner: Bool = false) {
        guard suspended else { return }
        suspended = false
        cancelStroke(preserveClickTail: fromCorner)
        onStatus?()
    }

    func bind(_ corner: Corner, to action: CornerAction) {
        guard action.storedValue != nil else {
            shortcutError("Couldn’t save the shortcut.")
            return
        }
        var next = mappings
        next[corner] = action == .off ? nil : action
        writeLayout(gestures, mappings: next)
    }

    // No gestures may trigger while the application chooser is open.
    func setChoosingApplication(_ value: Bool) {
        choosingApp = value
        cancelStroke()
    }

    func editEdge(_ side: Side, change: (inout EdgeSetting) -> Void) {
        var next = options
        change(&next[side])
        applyOptions(next)
    }

    func changeWidth(_ width: Double) {
        var next = options
        next.width = width
        applyOptions(next)
    }

    func tuneCorners(width: Double? = nil, interval: Double? = nil) {
        let next = CornerOptions(width: width ?? cornerOptions.width,
                                 interval: interval ?? cornerOptions.interval)
        guard next != cornerOptions else { return }
        writeLayout(GestureSettings(edges: options, corners: next), mappings: mappings)
    }

    func saveEdges() {
        savedEdges = options
        defaults.set(GestureSettings(edges: options).values, forKey: Self.savedKey)
    }

    func applyOptions(_ next: Options) {
        guard next != options else { return }
        writeLayout(GestureSettings(edges: next, corners: cornerOptions), mappings: mappings)
    }

    func togglePointer(_ enabled: Bool) {
        suspended = false
        wantsPointer = enabled
        defaults.set(enabled, forKey: "edgeProtection")
        restart()
    }

    func toggleHUD(_ enabled: Bool) {
        showsHUD = enabled
        defaults.set(enabled, forKey: "showHUD")
        if !enabled { hideHUD?() }
    }

    func resetOptions() {
        if displayProfile != nil {
            writeLayout(baseGestures, mappings: baseMappings)
            return
        }
        writeLayout(GestureSettings(), mappings: [:])
        feel = Feel()
        defaults.set(feel.values, forKey: "feel.v5")
        togglePointer(true)
        toggleHUD(true)
    }

    func setMode(_ next: Mode) {
        if next == .live && suspended { resumeGestures(); return }
        guard next != mode else { return }
        suspended = false
        previewPinned = false
        mode = next
        restart()
    }

    func setVisible(_ shown: Bool) {
        let changed = shown != visible
        visible = shown
        if !shown { closeScale(); closeVideo() }
        if mode == .practice && changed { restart() }
        else if shown { refresh() }
    }

    func setSleeping(_ value: Bool) {
        sleeping = value
        restart()
    }

    func refresh() {
        let otherApp = !NSRunningApplication.runningApplications(withBundleIdentifier: "pro.trackpad.mac").isEmpty
        if otherApp != conflict {
            restart()
        } else {
            if activeEdge == nil { syncReadings() }
            updatePointer()
        }
    }

    func requestProtection() {
        if !AXIsProcessTrusted() { PointerFilter.requestAccess() }
        refresh()
    }

    private func updatePointer() {
        let allowed = AXIsProcessTrusted()
        if trusted != allowed { trusted = allowed }
        let monitoring = connected && !sleeping && !conflict && mode != .paused
        let needed = wantsPointer && monitoring
        let ready = needed && allowed && pointer.install()
        if !ready { stopWeighing(); pointer.remove() }
        if ready != pointerReady {
            cancelStroke()
            pointerReady = ready
            onStatus?()
        }
        if monitoring && accessCheck == nil {
            accessCheck = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                    guard let self else { return }
                    self.refreshMic()
                    self.recheckDevices()
                    if AXIsProcessTrusted() != self.trusted ||
                        (self.pointerReady && !self.pointer.installed) {
                        self.updatePointer()
                    }
                }
            }
        }
    }

    private func recheckDevices() {
        guard connected, !scaleOpen, !timeline.tracking, feel.devices != 0, engine.tracking == nil, cornerDetector.tracking == nil,
              !draggingDemo, !choosingApp, !rewriting, !suspended else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastDeviceCheck > 8, now - lastTouch > 0.6 else { return }
        lastDeviceCheck = now
        let live = KNActiveDevices()
        if live != devices || (live & feel.devices != feel.devices &&
            KNAvailableDevices(feel.devices) & ~live != 0) {
            restart(automatic: true)
        }
    }

    private func refreshMic() {
        let state = feel.micMarker || uses(.microphone) ? Microphone.current() : nil
        if mic != state {
            mic = state
            onStatus?()
        }
    }

    private func syncReadings() {
        refreshMic()
        if mode == .live {
            light = outputs.read(.left)?.value
            keyboard = outputs.read(.keyboard)?.value
            let audio = outputs.read(.right)
            sound = audio?.value
            muted = audio?.muted == true
        } else {
            keyboard = mode == .practice ? previewValues[.keyboard] : nil
            light = mode == .practice ? previewValues[.left] : nil
            sound = mode == .practice ? previewValues[.right] : nil
            muted = false
        }
    }

    private func cancelStroke(preserveClickTail: Bool = false) {
        _ = timeline.cancel()
        video.finishGesture()
        if demoBoost { demoBoost = false }
        windowMover.cancelPending()
        rewriteTask?.cancel()
        rewriteTask = nil
        rewriting = false
        armedPID = nil
        demoGate = nil
        if engine.tracking != nil { engine.stop() }
        outputs.cancelVolume()
        nextVolumeHUD = 0
        deferredVolumeHUD = nil
        haptics.endLevel()
        activeEdge = nil
        if !preserveClickTail || pointer.holding { pointer.cancel() }
        lastPin = nil
        cornerDetector.reset()
        clearPreview?.cancel()
        previewAction = nil
        idleTimeout?.cancel()
        idleTimeout = nil
        draggingDemo = false
        hideHUD?()
    }

    func shutdown() {
        stopWeighing()
        verification?.cancel()
        retry?.cancel()
        accessCheck?.cancel()
        accessCheck = nil
        generation &+= 1
        focusGuard.reset()
        hadContacts = false
        cancelStroke()
        pointer.remove()
        pointerReady = false
        if Session.listening === self {
            Session.listening = nil
            KNStop()
        }
        connected = false
        devices = 0
        receivedContact = false
    }

    func restart(automatic: Bool = false) {
        shutdown()
        engine = Adjustment()
        if !automatic { retryNumber = 0 }
        problem = nil
        conflict = !NSRunningApplication.runningApplications(withBundleIdentifier: "pro.trackpad.mac").isEmpty
        defer { onStatus?() }
        guard !sleeping else { return }
        syncReadings()
        guard needsStream, mode != .paused, (visible || mode == .live),
              !(mode == .live && conflict) else { return }
        Session.listening = self
        let result = feel.sideFingers != .one && wantsPointer
            ? KNStartWithPairs(generation, capture, feel.devices, capturePair, captureMouse)
            : KNStartForDevice(generation, capture, feel.devices)
        switch result {
        case KNReady:
            connected = true
            devices = KNActiveDevices()
            pointer.suppressScroll = devices & 2 != 0
            updatePointer()
            verification = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                if !KNRunning() { self?.failed("Couldn’t start reading trackpad input.") }
            }
        case KNNoPad: failed("The selected device wasn’t found.")
        case KNMissingAPI: failed("Touch input is unavailable on this version of macOS.", mayRetry: false)
        default: failed("Couldn’t connect to the trackpad.")
        }
    }

    private func failed(_ text: String, mayRetry: Bool = true) {
        shutdown()
        problem = text
        onStatus?()
        if mayRetry && retryNumber < 2 {
            retryNumber += 1
            retry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.restart(automatic: true)
            }
        }
    }

    private func note(_ text: String) {
        messageID &+= 1
        let id = messageID
        problem = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.messageID == id && self?.connected == true { self?.problem = nil }
        }
    }

    /// The onscreen pad is a separate, local teaching aid. A mouse drag
    /// can never write to the system or feed into a live hardware stroke.
    func simulate(_ side: Side, from baseline: Double, travel: Double, fine: Bool = false) {
        guard mode == .practice, !scaleOpen, !profileMuted, let edge = options[side].target else { return }
        if !draggingDemo {
            cancelStroke()
            draggingDemo = true
            demoGate = DirectionGate(start: 0)
        }
        if !edge.isLevel {
            activeEdge = edge
            let position = options[side].inverted ? -travel : travel
            if let direction = demoGate?.update(position: position, once: edge.locksDirection) {
                preview(CornerAction.forEdge(edge, direction).title)
            }
            return
        }
        guard var level = Level(edge: edge, value: baseline) else { return }
        let precise = feel.precision || fine
        level.move(by: travel * options[side].signedGain * (precise ? 0.25 : 1))
        let previous = activeEdge == edge ? (previewValues[edge] ?? baseline) : baseline
        displayLevel(edge, Reading(device: 0, value: level.value), previous: previous)
    }

    func finishSimulation() {
        guard draggingDemo else { return }
        draggingDemo = false
        activeEdge = nil
        demoGate = nil
        haptics.endLevel()
    }

    private func displayLevel(_ edge: PadEdge, _ reading: Reading, previous: Double) {
        if activeEdge != edge { activeEdge = edge }
        if mode == .practice { previewValues[edge] = reading.value }
        if edge == .left { light = reading.value }
        else if edge == .keyboard { keyboard = reading.value }
        else {
            if sound != reading.value { sound = reading.value }
            if muted != reading.muted { muted = reading.muted }
        }
        if feel.haptics, haptics.level(edge, from: previous, to: reading.value, at: touchTime) {
            onHaptic?()
        }
    }

    private func haptic() {
        if feel.haptics, haptics.action(at: touchTime) { onHaptic?() }
    }

    private func preview(_ title: String) {
        previewAction = title
        clearPreview?.cancel()
        clearPreview = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.7)) } catch { return }
            self?.previewAction = nil
        }
    }

    private func success(_ symbol: String, _ text: String) {
        if showsHUD { onShortcutHUD?(symbol, text, false) }
    }

    private func startRewrite(concise: Bool) {
        guard !rewriting else { return }
        if let message = Rewrite.unavailable { shortcutError(message); return }
        rewriting = true
        success("wand.and.stars", "Rewriting text…")
        rewriteTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.listeningNow == true else { return }
            let error = await Rewrite.run(concise: concise)
            guard !Task.isCancelled, let self else { return }
            self.rewriting = false
            if let error { self.shortcutError(error) }
            else { self.success("checkmark", "Text rewritten") }
        }
    }

    private func shortcutError(_ text: String) {
        note(text)
        if showsHUD { onShortcutHUD?("exclamationmark.triangle.fill", text, true) }
    }

    private func openApplication(_ target: ApplicationTarget) {
        guard let url = target.validatedURL() else {
            shortcutError("App not found. Select it again in Corners.")
            return
        }
        let token = generation
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            guard app == nil || error != nil else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.shortcutError("Couldn’t open the selected app.")
            }
        }
    }

    private func perform(_ action: CornerAction) {
        let allowed = wantsPointer && pointerReady && pointer.installed && AXIsProcessTrusted()
        if suspended {
            guard action == .pauseGestures, mode == .live, allowed else { return }
            resumeGestures(fromCorner: true)
            haptic()
            success("play.circle", "Gestures resumed")
            return
        }
        switch action.dispatch(mode: mode, protected: allowed, listening: listeningNow) {
        case .ignore: return
        case .preview(let title):
            haptic()
            preview(title)
        case .execute(let command):
            haptic()
            execute(command)
        }
    }

    private func execute(_ action: CornerAction) {
        switch action {
        case .off: break
        case .panel: onOpen?()
        case .application(let target): openApplication(target)
        case .pauseGestures:
            cancelStroke(preserveClickTail: true)
            suspended = true
            onStatus?()
            success(action.symbol, "Gestures paused")
        case .shortcut(let name):
            guard let url = CornerAction.shortcutURL(name), NSWorkspace.shared.open(url) else {
                shortcutError("Couldn’t open Shortcuts.")
                return
            }
        case .lastApp:
            let target = NSWorkspace.shared.frontmostApplication == currentApp ? windowMover.previousApp : currentApp
            guard let target, !target.isTerminated, target.activate(options: []) else {
                shortcutError("The previous app is unavailable.")
                return
            }
        case .screenshot:
            if !SystemKeys.send(.screenshot) { shortcutError("Couldn’t open the screenshot toolbar.") }
        case .clipboard(let copy):
            if !SystemKeys.send(copy ? .copy : .paste) { shortcutError("Switch to the target app first.") }
            else { success(action.symbol, action.title) }
        case .navigation(let edge, let positive):
            guard let pid = foregroundPID,
                  SystemKeys.navigate(edge, positive: positive, pid: pid) else {
                shortcutError("Switch to the target app first.")
                return
            }
            success(action.symbol, action.title)
        case .rewrite(let concise): startRewrite(concise: concise)
        case .microphone(let enabled):
            guard let before = Microphone.current(),
                  let after = Microphone.setMuted(!(enabled ?? before.muted), device: before.device) else {
                shortcutError("This microphone doesn’t support muting.")
                return
            }
            mic = after
            onStatus?()
            success(after.muted ? "mic.slash.fill" : "mic.fill", after.muted ? "Microphone muted" : "Microphone unmuted")
        case .nightShift:
            if let enabled = Lighting.toggleNightShift() {
                success(action.symbol, enabled ? "Night Shift on" : "Night Shift off")
            } else { shortcutError("Couldn’t adjust Night Shift on this display.") }
        case .pair(let vertical, let swap):
            if let error = windowMover.arrangePair(vertical: vertical, swap: swap, exitFullScreen: true) {
                shortcutError(error)
            } else { success(action.symbol, action.title) }
        case .media(let key):
            guard MediaKeys.send(key) else {
                shortcutError("Couldn’t send the media command.")
                return
            }
            if showsHUD { onShortcutHUD?(action.symbol, action.title, false) }
        case .window(let layout):
            if let error = windowMover.apply(layout, exitFullScreen: true) { shortcutError(error) }
            else if showsHUD { onShortcutHUD?(action.symbol, action.title, false) }
        case .mute:
            let audio = outputs.toggleMute()
            if let audio { sound = audio.value; muted = audio.muted }
            else { note("This audio output doesn’t support muting.") }
            if showsHUD { onHUD?(.right, audio) }
        case .showBrightness, .showVolume, .showKeyboard:
            let channel: PadEdge = action == .showBrightness ? .left : (action == .showVolume ? .right : .keyboard)
            onHUD?(channel, outputs.read(channel))
        }
    }

    fileprivate func accept(_ incoming: Sample) {
        let first = incoming.count > 0 && !hadContacts
        hadContacts = incoming.count > 0
        guard focusGuard.accepts(incoming), !scaleOpen, connected, mode != .paused, !draggingDemo,
              !conflict, !choosingApp else { return }
        if first || timeline.tracking || engine.tracking != nil || cornerDetector.tracking != nil {
            // Check before every active write in case SwiftUI delivered a touch
            // ahead of the workspace notification. Never cross an unknown focus.
            guard let app = NSWorkspace.shared.frontmostApplication else {
                invalidateInput()
                return
            }
            if app.processIdentifier != foregroundPID {
                recordActivation(app)
                return
            }
        }
        guard anyEdge || videoReady || videoPreview else { return }
        var sample = incoming
        if sample.count > 0 { lastTouch = ProcessInfo.processInfo.systemUptime }
        if wantsPointer {
            // With protection enabled, never fall back to live, unprotected writes.
            guard pointerReady else { return }
            if (sample.count == 1 || sample.second != nil) && !pointer.installed {
                cancelStroke()
                pointerReady = false
                onStatus?()
                return
            }
            // A new button press during a protected stroke is suppressed by the
            // tap. It must not be mistaken for a pre-existing, genuine drag.
            if pointer.holding { sample.dragging = false }
        }
        if !receivedContact && (sample.count == 1 || sample.second != nil) && sample.x.isFinite && sample.y.isFinite {
            receivedContact = true
        }
        // Reject queued events before the 125 ms cursor lease expires.
        if sample.time + 0.10 <= Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 {
            if sample.count == 0 { engine = Adjustment() } else { engine.stop() }
            cancelStroke()
            return
        }
        if sample.count == 1 || sample.second != nil {
            let flags = NSEvent.modifierFlags
            sample.allowEdgeStart = !feel.gated || flags.contains(.control) || flags.contains(.function)
            sample.precise = feel.precision || flags.contains([.shift, .option])
            sample.activeBand = feel.band
        }
        let demonstration = videoPreview
        let overlay = (demonstration || videoReady) && pointerReady && !suspended
        var layout = inputGestures.edges
        let corners = feel.corners(inputGestures.corners, edgeWidth: layout.width)
        // The temporary route masks only this horizontal assignment. The
        // ordinary engine still arbitrates a vertical slide from either end.
        if overlay {
            let side = video.side
            let setting = layout[side]
            layout[side].target = nil
            if first { timeline = Timeline() }
            let wasOn = timeline.tracking
            let motion = timeline.feed(sample, side: side, width: layout.width,
                                       setting: setting, cornerWidth: corners.width)
            if !wasOn && timeline.tracking && !demonstration { video.begin() }
            if timeline.tracking && !demonstration { video.keepAlive(at: sample.time) }
            if timeline.committed {
                engine.stop()
                cornerDetector.reset()
            }
            if motion != .idle {
                if demonstration { demonstrate(motion) }
                else { video.handle(motion) }
                if motion != .restore { haptic() }
            }
            if wasOn && !timeline.tracking { video.finishGesture(lifted: sample.count == 0) }
        } else if timeline.tracking {
            invalidateInput()
            return
        }
        let enabled = suspended ? enabledCorners.filter { inputMappings[$0] == .pauseGestures } : enabledCorners
        let corner = pointerReady && !enabled.isEmpty && !demonstration && !timeline.committed
            ? cornerDetector.feed(sample, enabled: enabled, options: corners) : nil
        let wasTracking = engine.tracking != nil
        let event: Update = suspended || demonstration || timeline.committed ? .idle :
            engine.feed(sample, options: layout, mode: mode, practice: previewValues, controls: outputs)
        if !wasTracking && engine.tracking != nil { armedPID = foregroundPID }
        let guarding = engine.tracking != nil || cornerDetector.tracking != nil || timeline.tracking
        let sliding = engine.adjusting || engine.holdingAfterFailure || timeline.committed
        if pointerReady, let result = pointer.follow(sample, protect: guarding,
            confirmed: sliding || cornerDetector.tracking != nil, adjusting: sliding) {
            lastPin = result
        }
        if let corner, let action = inputMappings[corner],
           mode == .practice || (foregroundPID != nil && foregroundPID == NSWorkspace.shared.frontmostApplication?.processIdentifier) {
            perform(action)
        }
        if !guarding {
            idleTimeout?.cancel()
            idleTimeout = nil
        } else {
            lastFrame = sample.time
            if idleTimeout == nil {
                idleTimeout = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                        guard let self else { return }
                        let now = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
                        if now - self.lastFrame > 0.35 {
                            self.cancelStroke()
                            return
                        }
                    }
                }
            }
        }
        switch event {
        case .idle: break
        case .command(let channel, let direction):
            guard mode == .practice || (armedPID != nil && armedPID == NSWorkspace.shared.frontmostApplication?.processIdentifier) else { return }
            activeEdge = channel
            perform(CornerAction.forEdge(channel, direction))
        case .finished:
            armedPID = nil
            activeEdge = nil
            if sample.count == 0 && mode == .live {
                if !outputs.finishVolume() {
                    sound = nil
                    note("Volume stopped. Check the current audio output.")
                    if showsHUD { onHUD?(.right, nil) }
                } else if showsHUD, let deferredVolumeHUD {
                    onHUD?(.right, deferredVolumeHUD)
                }
            } else { outputs.cancelVolume() }
            nextVolumeHUD = 0
            deferredVolumeHUD = nil
            haptics.endLevel()
        case .display(let edge, let reading, let previous):
            displayLevel(edge, reading, previous: previous)
            if mode == .live && showsHUD {
                if edge != .right { onHUD?(edge, reading) }
                else if sample.time >= nextVolumeHUD {
                    nextVolumeHUD = sample.time + 1.0 / 30
                    deferredVolumeHUD = nil
                    onHUD?(edge, reading)
                } else { deferredVolumeHUD = reading }
            }
        case .unavailable(let edge):
            activeEdge = nil
            outputs.cancelVolume()
            nextVolumeHUD = 0
            deferredVolumeHUD = nil
            haptics.endLevel()
            if edge == .keyboard {
                keyboard = nil
                note("Keyboard brightness can’t be adjusted.")
            } else if edge == .left {
                light = nil
                note("Built-in display brightness can’t be adjusted.")
            } else {
                sound = nil
                note("Volume can’t be adjusted for this output.")
            }
            if mode == .live && showsHUD { onHUD?(edge, nil) }
        }
    }
}

// The sheet owns one temporary pressure subscription on the existing stream.
// Closing it, losing foreground status, or losing protection invalidates the
// subscription before the pointer is released. Nothing here writes defaults.
extension Session {
    var scaleUnavailable: String? {
        if mode == .paused || suspended { return "Choose Practice or Active before starting the scale." }
        if conflict { return "Quit trackpad.pro before using the scale." }
        if sleeping || !connected || devices & 4 == 0 { return "Connect the built-in Force Touch trackpad." }
        if !wantsPointer { return "Turn on pointer protection in Settings → General." }
        if !trusted { return "Close Scale and grant Accessibility access to Kenar." }
        if !pointerReady || !pointer.installed { return "Waiting for pointer and click protection." }
        if !KNScaleAvailable() { return "This trackpad has no supported pressure signal." }
        if objectMode && !KNForceAvailable() { return "Direct force unavailable. Try Fingertip on this Mac." }
        return nil
    }

    func chooseObject(_ enabled: Bool) {
        guard scaleOpen, !weighing, enabled != objectMode else { return }
        objectMode = enabled
        clearScaleResult()
    }

    private func clearScaleResult() {
        scaleReading = ScaleReading()
        scaleNotice = nil
        objectPhase = .clear
        objectResult = nil
    }

    func setReference(_ mass: Double?) {
        guard scaleOpen, objectMode, !weighing else { return }
        if let mass {
            guard let raw = objectResult, let value = MassReference(units: raw, grams: mass) else { return }
            reference = value
        } else { reference = nil }
        clearScaleResult()
    }

    func openScale() {
        guard !scaleOpen, !choosingApp, !editing else { return }
        invalidateInput()
        scaleOpen = true
        if visible && !connected && mode != .paused && !conflict { restart() }
        onStatus?()
    }

    func closeScale() {
        guard scaleOpen else { return }
        stopWeighing()
        clearScaleResult()
        reference = nil
        objectMode = true
        invalidateInput()
        scaleOpen = false
        if connected && !needsStream { shutdown() }
        onStatus?()
    }

    func startWeighing() {
        guard scaleOpen, !weighing, visible, scaleUnavailable == nil,
              Session.listening === self else { return }
        Self.nextScaleID &+= 1
        let token = Self.nextScaleID
        guard KNSetScaleHandler(token, captureScale) else {
            scaleNotice = "Pressure unavailable. Reconnect your trackpad."
            return
        }
        if objectMode && !KNSetForceHandler(token, captureForce) {
            _ = KNSetScaleHandler(0, nil)
            scaleNotice = "Direct force unavailable. Try Fingertip."
            return
        }
        invalidateInput()
        clearScaleResult()
        scaleID = token
        scaleStarted = touchTime
        lastScaleFrame = scaleStarted
        // Starting by click must never tare the finger used to press Start.
        let pressed = hadContacts || NSEvent.pressedMouseButtons != 0
        ignoreStartTouch = !objectMode && pressed
        direct = DirectWeighing(start: scaleStarted, touched: pressed)
        scaleNotice = ignoreStartTouch ? "Lift your finger, then rest it lightly on the pad." : nil
        scaleMeter.reset()
        pointer.suppressScroll = true
        weighing = true
        scaleTimer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                guard let self, self.weighing, self.scaleID == token else { return }
                let now = self.touchTime
                if now >= self.scaleStarted + 60 {
                    self.stopWeighing()
                    self.scaleNotice = "Time is up. Clear the trackpad before restarting."
                    return
                }
                guard self.visible, self.pointerReady, self.pointer.installed else {
                    self.stopWeighing()
                    return
                }
                if self.objectMode {
                    self.direct.tick(now)
                    if self.objectPhase != self.direct.phase { self.objectPhase = self.direct.phase }
                    if let result = self.direct.result {
                        self.objectResult = result
                        self.stopWeighing()
                        return
                    }
                    continue
                }
                if now - self.lastScaleFrame >= 0.30 {
                    self.ignoreStartTouch = false
                    self.scaleNotice = nil
                }
                self.scaleMeter.expire(at: now)
                self.publishScale()
            }
        }
    }

    func tareScale() {
        guard weighing, !objectMode, !ignoreStartTouch else { return }
        scaleMeter.tare()
        publishScale()
    }

    func stopWeighing() {
        guard weighing else { return }
        scaleID = 0
        if objectMode { _ = KNSetForceHandler(0, nil) }
        direct = DirectWeighing()
        _ = KNSetScaleHandler(0, nil)
        scaleTimer?.cancel()
        scaleTimer = nil
        pointer.suppressScroll = devices & 2 != 0
        // A displayed estimate may still be moving. Retain only stable values.
        let result = scaleMeter.held ?? (scaleMeter.phase == .stable ? scaleMeter.grams : nil)
        scaleMeter.reset()
        scaleReading = ScaleReading(grams: result.map { Int($0.rounded()) })
        scaleNotice = nil
        weighing = false
        invalidateInput()
    }

    private func publishScale() {
        let next = ScaleReading(phase: scaleMeter.phase, grams: scaleMeter.grams.map { Int($0.rounded()) })
        if scaleReading != next { scaleReading = next }
    }

    fileprivate func acceptForce(_ token: UInt64, value: Double, time: Double) {
        guard objectMode, weighing, token == scaleID, scaleOpen, pointerReady, connected,
              time.isFinite, time >= scaleStarted, touchTime - time < 0.12 else { return }
        direct.force(value, time: time)
    }

    fileprivate func acceptScale(_ token: UInt64, count: Int, path: Int, pressure: Double, time: Double) {
        guard weighing, token == scaleID, scaleOpen, pointerReady, connected,
              time.isFinite, time >= lastScaleFrame, touchTime - time < 0.12 else { return }
        if time - lastScaleFrame >= 0.30 { ignoreStartTouch = false; scaleNotice = nil }
        lastScaleFrame = time
        if ignoreStartTouch {
            if count == 0 { ignoreStartTouch = false; scaleNotice = nil }
            return
        }
        let sample = Sample(count: count, path: path, x: 0.5, y: 0.5, time: time)
        _ = pointer.follow(sample, protect: count > 0, confirmed: true, adjusting: false)
        if objectMode {
            direct.contact(count > 0, time: time)
            return
        }
        scaleMeter.feed(count: count, path: path, pressure: pressure, time: time)
        if count == 0 {
            if scaleMeter.held != nil { stopWeighing() }
            else { publishScale() }
        }
    }
}


extension Session {
    func openVideo() {
        guard !scaleOpen, !videoPanelOpen, !editing, !choosingApp else { return }
        invalidateInput()
        demoSeconds = 90
        videoPanelOpen = true
    }

    func closeVideo() {
        guard videoPanelOpen else { return }
        invalidateInput()
        videoPanelOpen = false
    }

    func demonstrate(_ action: Timeline.Event) {
        guard videoPanelOpen else { return }
        switch action {
        case .seek(let value): demoSeconds = min(180, max(0, demoSeconds + value))
        case .boost: demoBoost = true
        case .restore: demoBoost = false
        case .idle: break
        }
    }
}
