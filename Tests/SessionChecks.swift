import AppKit
import EdgeCore

// An isolated property store. These checks do not change the user's preferences,
// open a panel, start a hardware stream or move the system pointer.
private final class SettingsStore: UserDefaults {
    var values: [String: Any] = ["width": 0.065, "gain": 1.4, "left": false,
                                 "right": true, "top": "left", "topRight": "mute",
                                 "showHUD": false, "edgeProtection": true]
    override func dictionaryRepresentation() -> [String: Any] { values }
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func register(defaults registrationDictionary: [String: Any]) {
        values.merge(registrationDictionary) { old, _ in old }
    }
}

@main
struct SessionChecks {
    @MainActor static func main() {
        let store = SettingsStore()
        let original = Session(defaults: store)
        precondition(original.mode == .practice && !original.connected)
        precondition(original.options == Options(width: 0.065, gain: 1.4, left: false, top: .left))
        precondition(original.wantsPointer && !original.showsHUD && original.mappings[.topRight] == .mute)

        let prior = store.values as NSDictionary
        precondition(original.video.side == .bottom && !original.video.safari && !original.video.chrome)
        precondition(!original.videoReady && original.video.route == nil)
        original.openVideo()
        precondition(original.videoPanelOpen && original.demoSeconds == 90 && !original.demoBoost)
        original.demonstrate(.seek(5))
        precondition(original.demoSeconds == 95)
        original.demonstrate(.seek(120))
        precondition(original.demoSeconds == 180)
        original.demonstrate(.seek(-120))
        original.demonstrate(.seek(-120))
        precondition(original.demoSeconds == 0)
        original.demonstrate(.boost)
        precondition(original.demoBoost)
        original.demonstrate(.restore)
        precondition(!original.demoBoost)
        original.demonstrate(.boost)
        original.closeVideo()
        precondition(!original.videoPanelOpen && !original.demoBoost && prior.isEqual(to: store.values))
        let target = UUID(), id = UUID()
        for value in [-121, -120, -1, 0, 1, 120, 121] {
            let input = SafariVideo.payload("seek", target: target, id: id, seconds: value)
            precondition((input != nil) == (value != 0 && abs(value) <= 120))
        }
        precondition(SafariVideo.payload("probe", target: nil, id: nil, seconds: 0) != nil)
        precondition(SafariVideo.payload("seek", target: nil, id: id, seconds: 1) == nil)
        precondition(SafariVideo.payload("unknown", target: target, id: id, seconds: 0) == nil)
        precondition(SafariVideo.payload("boost", target: target, id: nil, seconds: 0) == nil)
        let host = try! VideoSetup.hostData(executable: "/example/Kenar")
        let config = try! JSONSerialization.jsonObject(with: host) as! [String:Any]
        precondition(config["allowed_origins"] as? [String] == [VideoSetup.origin])
        print("PASS  Video demo stays local, restores speed and leaves profiles intact. Browser commands are bounded.")

        original.openScale()
        precondition(original.scaleOpen && original.scaleUnavailable != nil && !original.listeningNow)
        precondition(original.objectMode && original.reference == nil)
        original.setReference(10)
        precondition(original.reference == nil)
        original.chooseObject(false)
        precondition(!original.objectMode && original.objectResult == nil)
        original.startWeighing()
        original.tareScale()
        original.simulate(.right, from: 0.6, travel: 0.1)
        precondition(!original.weighing && !original.draggingDemo && original.activeEdge == nil)
        precondition(original.scaleReading == ScaleReading() && Session.listening == nil)
        original.closeScale()
        precondition(original.objectMode && original.reference == nil)
        precondition(!original.scaleOpen && original.mode == .practice && prior.isEqual(to: store.values))
        original.openScale()
        original.setVisible(false)
        precondition(!original.scaleOpen && !original.weighing && prior.isEqual(to: store.values))
        print("PASS  Scale sheet blocks regular input, refuses missing hardware and preserves preferences")

        original.editEdge(.top) { $0 = EdgeSetting(target: .right, gain: 0.6, inverted: true) }
        original.editEdge(.right) { $0.target = .left }
        original.tuneCorners(width: 0.09, interval: 0.42)
        original.saveEdges()
        let personal = original.options
        original.applyOptions(EdgePreset.horizontal.options)
        let reopened = Session(defaults: store)
        precondition(reopened.savedEdges == personal && reopened.options == EdgePreset.horizontal.options)
        precondition(reopened.cornerOptions == CornerOptions(width: 0.09, interval: 0.42))
        guard let saved = reopened.savedEdges else { fatalError("Personal layout lost") }
        reopened.applyOptions(saved)
        precondition(reopened.options == personal && reopened.wantsPointer && !reopened.showsHUD)
        precondition(reopened.mappings[.topRight] == .mute && reopened.cornerOptions == original.cornerOptions)

        reopened.simulate(.top, from: 0.6, travel: 0.2)
        precondition(reopened.activeEdge == .right && abs((reopened.sound ?? 0) - 0.48) < 1e-8)
        reopened.finishSimulation()
        reopened.simulate(.right, from: 0.6, travel: 0.1)
        precondition(reopened.activeEdge == .left && abs((reopened.light ?? 0) - 0.74) < 1e-8)
        reopened.finishSimulation()
        reopened.simulate(.left, from: 0.5, travel: 0.1)
        precondition(!reopened.draggingDemo && reopened.activeEdge == nil)
        precondition(Session(defaults: store).options == personal && Session.listening == nil)
        let storedApp = try! PropertyListEncoder().encode([
            "path": "/Applications/Kenar Example.app", "bundleID": "test.kenar.example"
        ])
        let app = CornerAction(storedValue: storedApp)
        reopened.bind(.bottomLeft, to: app)
        reopened.bind(.bottomRight, to: .window(.restore))
        reopened.bind(.topLeft, to: .media(.previous))
        let updated = Session(defaults: store)
        precondition(updated.mappings[.bottomLeft] == app && updated.mappings[.bottomRight] == .window(.restore))
        precondition(updated.mappings[.topLeft] == .media(.previous) && updated.mappings[.topRight] == .mute)
        updated.bind(.bottomLeft, to: .off)
        precondition(Session(defaults: store).mappings[.bottomLeft] == nil)
        precondition(store.values["bottomLeft"] as? String == "off")
        precondition(updated.options == personal && updated.cornerOptions == original.cornerOptions)
        precondition(updated.savedEdges == personal && Session.listening == nil)
        precondition(updated.feel == Feel())
        updated.changeBand(.lowerHalf)
        updated.changeFeel(\.gated, to: true)
        updated.changeFeel(\.precision, to: true)
        updated.changeFeel(\.linkedCorners, to: true)
        updated.bind(.bottomLeft, to: .shortcut("Deneme + Test"))
        updated.applyOptions(Options(width: 0.03, top: .keyboard, bottom: .rewrite))
        let v5 = Session(defaults: store)
        precondition(v5.feel.band == .lowerHalf && v5.feel.gated && v5.feel.precision)
        precondition(abs(v5.effectiveCorners.width - 0.08) < 1e-8)
        precondition(v5.mappings[.bottomLeft] == .shortcut("Deneme + Test"))
        precondition(v5.options == updated.options && v5.savedEdges == personal)
        v5.simulate(.top, from: 0.6, travel: 0.2)
        precondition(abs((v5.keyboard ?? 0) - 0.65) < 1e-8)
        v5.finishSimulation()
        v5.simulate(.bottom, from: 0.5, travel: 0.09)
        precondition(v5.previewAction == nil)
        v5.simulate(.bottom, from: 0.5, travel: 0.1)
        precondition(v5.previewAction == CornerAction.rewrite(concise: true).title && !v5.rewriting)
        v5.simulate(.bottom, from: 0.5, travel: -0.2)
        precondition(v5.previewAction == CornerAction.rewrite(concise: true).title)
        v5.finishSimulation()
        v5.editEdge(.bottom) { $0 = EdgeSetting(target: .clipboard, inverted: true) }
        v5.simulate(.bottom, from: 0.5, travel: 0.1)
        precondition(v5.previewAction == CornerAction.clipboard(copy: false).title)
        v5.simulate(.bottom, from: 0.5, travel: 0)
        precondition(v5.previewAction == CornerAction.clipboard(copy: true).title)
        v5.finishSimulation()
        precondition(Session.listening == nil && !v5.markedMic)
        precondition(Rewrite.replacement(for: "\n  İki sözcük \t", reply: " tek\n") == "\n  tek \t")
        precondition(Rewrite.replacement(for: "two ", reply: "2") == "2 ")
        precondition(Rewrite.replacement(for: "a", reply: " \t\n") == nil)
        precondition(Rewrite.replacement(for: "a", reply: String(repeating: "a", count: 6001)) == nil)
        print("PASS · migration, relaunch, precision, v5 layout, preview dispatch, rewrite boundaries")
        checkSessionLifecycle()
        print("PASS · remembered mode, restored input startup, closing Settings and returning to video")
        checkProfiles()
        print("PASS · v6 profile migration, practice focus, editing, exclusions, reset and persistence")
        checkHaptics()
        print("PASS · haptic delivery, clamping, indicator independence and opt-out across relaunch")
    }

    @MainActor private static func checkSessionLifecycle() {
        let store = SettingsStore()
        store.values["timeline.edge"] = "top"
        store.values["timeline.safari"] = true
        let first = Session(defaults: store)
        precondition(first.mode == .practice)
        // Sleeping allows restart requests without starting a hardware stream.
        first.setSleeping(true)
        first.setMode(.live)
        let restored = Session(defaults: store)
        precondition(restored.mode == .live && !restored.connected)
        restored.setSleeping(true)
        let before = restored.generation
        restored.setVisible(true)
        precondition(restored.generation > before, "Restored Active needs to start the input stream")
        let generation = restored.generation
        restored.beginEditing(nil)
        precondition(restored.editing)
        restored.setChoosingApplication(true)
        restored.setVisible(false)
        precondition(!restored.editing && !restored.previewPinned && restored.mode == .live)
        precondition(restored.generation == generation, "Closing Settings must keep the active stream")
        precondition(restored.video.safari && restored.video.side == .top)
        restored.openVideo()
        precondition(restored.videoPanelOpen, "Hidden editors must not block video")
        restored.setVisible(false)
        precondition(!restored.videoPanelOpen && !restored.editing)
        restored.setMode(.paused)
        precondition(Session(defaults: store).mode == .paused)
        restored.setMode(.practice)
        precondition(Session(defaults: store).mode == .practice)
        store.values["gestureMode.v1"] = 999
        precondition(Session(defaults: store).mode == .practice && Session.listening == nil)
    }

    @MainActor private static func checkHaptics() {
        let store = SettingsStore()
        let session = Session(defaults: store)
        var pulses = 0
        session.onHaptic = { pulses += 1 }
        precondition(!session.showsHUD && session.feel.haptics)
        session.simulate(.right, from: 1, travel: 0.1)
        precondition(pulses == 0 && session.sound == 1)
        session.simulate(.right, from: 1, travel: -0.02)
        precondition(pulses == 1)
        session.finishSimulation()
        session.changeFeel(\.haptics, to: false)
        let reopened = Session(defaults: store)
        reopened.onHaptic = { pulses += 1 }
        reopened.simulate(.right, from: 0.5, travel: 0.2)
        precondition(!reopened.feel.haptics && pulses == 1)
        precondition(abs((reopened.sound ?? 0) - 0.78) < 1e-8)
        reopened.finishSimulation()
        reopened.changeFeel(\.haptics, to: true)
        reopened.simulate(.right, from: 0.78, travel: -0.03)
        precondition(pulses == 2 && Session.listening == nil)
        reopened.finishSimulation()
    }

    @MainActor private static func checkProfiles() {
        let chrome = "com.google.Chrome", preview = "com.apple.Preview"
        let spotify = "com.spotify.client", code = "com.microsoft.VSCode"
        let other = "test.kenar.unlisted"
        let apps = [(chrome, "Chrome"), (preview, "Preview"), (spotify, "Spotify"),
                    (code, "VS Code"), (other, "Other")]

        // Never overwrite a legacy top edge, reactivate an empty layout or
        // install shortcuts when the user has turned off pointer protection.
        let protectedLayouts: [[String: Any]] = [
            [:], ["top": "off", "right": false, "topRight": "off"],
            ["top": "off", "edgeProtection": false]
        ]
        for overrides in protectedLayouts {
            let legacy = SettingsStore()
            legacy.values.merge(overrides) { _, value in value }
            let session = Session(defaults: legacy)
            let original = session.baseGestures
            session.installStarters(apps)
            precondition(session.profiles.isEmpty && session.gestures == original)
            precondition(!session.connected && Session.listening == nil)
        }

        for location in Session.Placement.allCases {
            let test = SettingsStore()
            let custom = Session(defaults: test)
            let base = custom.baseGestures
            custom.installStarters(apps)
            precondition(custom.profiles.isEmpty)
            custom.addStarters(apps, at: location)
            guard let page = custom.profiles[preview] else { fatalError("Missing starter") }
            precondition(custom.baseGestures == base && custom.baseMappings == [.topRight: .mute])
            switch location {
            case .top: precondition(page.gestures.edges[.top].target == .pages)
            case .bottom: precondition(page.gestures.edges[.bottom].target == .pages && page.gestures.edges[.top] == base.edges[.top])
            case .corners:
                precondition(page.gestures == base && page.mappings[.bottomLeft] == .navigation(.pages, false))
                precondition(page.mappings[.bottomRight] == .navigation(.pages, true) && page.mappings[.topRight] == .mute)
            case .copy: precondition(page.gestures == base && page.mappings == custom.baseMappings)
            }
            custom.addStarters(apps, at: .copy)
            precondition(custom.profiles[preview] == page && Session(defaults: test).profiles == custom.profiles)
        }

        // A v5 snapshot supersedes the older flat "top" key in SettingsStore.
        let store = SettingsStore()
        let common = GestureSettings(edges: Options(width: 0.06, gain: 1.3, bottom: .clipboard),
                                     corners: CornerOptions(width: 0.09, interval: 0.4))
        let corners: [Corner: CornerAction] = [.topRight: .mute, .bottomLeft: .shortcut("Deneme")]
        let feel = Feel(values: ["gated": true, "precision": true, "band": "upperHalf"])
        store.values["gestureSettings.v3"] = common.values
        store.values["savedEdges.v3"] = GestureSettings(edges: EdgePreset.fine.options).values
        store.values["feel.v5"] = feel.values
        store.values["bottomLeft"] = ["shortcut": "Deneme"]
        let first = Session(defaults: store)
        precondition(first.mode == .practice && first.automatic && first.profiles.isEmpty)
        precondition(first.gestures == common && first.mappings == corners)
        first.installStarters(apps)
        let expected: [String: PadEdge] = [chrome: .tabs, preview: .pages, spotify: .tracks, code: .editor]
        precondition(Set(first.profiles.keys) == Set(expected.keys))
        for (id, edge) in expected {
            var layout = common
            layout.edges[.top].target = edge
            precondition(first.profiles[id]?.gestures == layout && first.profiles[id]?.mappings == corners)
        }

        // Test actual live routing without ever installing a tap / starting a device.
        // Sleeping prevents release-mode hardware I/O and gesture dispatch.
        let scratch = SettingsStore()
        scratch.values = store.values
        let live = Session(defaults: scratch)
        live.setSleeping(true)
        live.focusApplication(chrome)
        live.beginEditing(preview)
        live.endEditing()
        precondition(live.inputProfile?.bundleID == preview)
        live.setMode(.live)
        precondition(!live.previewPinned && live.inputProfile?.bundleID == chrome)
        live.beginEditing(preview)
        live.editEdge(.top) { $0 = EdgeSetting(target: .zoom, inverted: true) }
        live.bind(.topRight, to: .navigation(.pages, false))
        precondition(live.displayProfile?.bundleID == preview && live.inputProfile?.bundleID == chrome)
        precondition(live.inputGestures.edges[.top].target == .tabs && live.inputMappings == corners)
        live.focusApplication(spotify)
        precondition(live.inputGestures.edges[.top].target == .tracks && live.options[.top].target == .zoom)
        live.endEditing()
        live.focusApplication(preview)
        precondition(live.inputMappings[.topRight] == .navigation(.pages, false))
        precondition(live.inputGestures.edges[.top].inverted && live.options[.top].target == .zoom)
        live.setProfileEnabled(preview, enabled: false)
        precondition(!live.anyEdge && live.profileMuted)
        live.setAutomatic(false)
        precondition(live.anyEdge && live.inputMappings == corners && !live.profileMuted)
        precondition(!live.listeningNow && !live.connected && Session.listening == nil)
        live.shutdown()

        let session = Session(defaults: store)
        precondition(session.profiles == first.profiles && session.inputProfile == nil)
        session.focusApplication(chrome)
        precondition(session.inputProfile?.bundleID == chrome && session.options[.top].target == .tabs)
        session.simulate(.top, from: 0.5, travel: 0.12)
        precondition(session.draggingDemo && session.previewAction == CornerAction.navigation(.tabs, true).title)
        session.focusApplication(spotify)
        precondition(!session.draggingDemo && session.activeEdge == nil && session.previewAction == nil)
        precondition(session.options[.top].target == .tracks)
        session.focusApplication(chrome + ".helper")
        precondition(session.inputProfile == nil && session.inputGestures == common)
        session.focusApplication(nil)
        precondition(session.focusedID == nil && session.inputMappings == corners)

        // Practice can pin a different layout while the actual frontmost app changes.
        session.focusApplication(chrome)
        session.beginEditing(other)
        precondition(!session.editing && session.selectedID == nil)
        session.beginEditing(preview)
        precondition(session.editing && session.activeProfile?.bundleID == chrome)
        precondition(session.inputProfile?.bundleID == preview && session.uses(.pages))
        session.editEdge(.top) { $0 = EdgeSetting(target: .zoom, gain: 0.7, inverted: true) }
        session.changeWidth(0.04)
        session.tuneCorners(width: 0.07, interval: 0.35)
        session.bind(.topRight, to: .off)
        session.bind(.bottomRight, to: .media(.next))
        session.endEditing()
        session.focusApplication(code)
        precondition(!session.editing && session.previewPinned && session.activeProfile?.bundleID == code)
        precondition(session.inputProfile?.bundleID == preview && session.options.width == 0.04)
        precondition(session.cornerOptions == CornerOptions(width: 0.07, interval: 0.35))
        precondition(session.inputMappings == [.bottomLeft: .shortcut("Deneme"), .bottomRight: .media(.next)])
        session.simulate(.top, from: 0.5, travel: 0.12)
        precondition(session.previewAction == CornerAction.navigation(.zoom, false).title)
        session.followFrontmost()
        precondition(!session.previewPinned && !session.draggingDemo && session.previewAction == nil)
        precondition(session.inputProfile?.bundleID == code && session.uses(.editor))
        precondition(session.inputMappings == corners && Session(defaults: store).profiles == session.profiles)

        session.beginEditing(nil)
        session.endEditing()
        precondition(session.previewPinned && session.inputProfile == nil && session.gestures == common)
        session.setAutomatic(false)
        session.focusApplication(preview)
        precondition(!session.previewPinned && session.activeProfile == nil && session.inputGestures == common)
        precondition(!Session(defaults: store).automatic)
        session.setAutomatic(true)
        precondition(session.uses(.zoom) && session.inputProfile?.bundleID == preview)
        session.setProfileEnabled(preview, enabled: false)
        precondition(session.profileMuted && !session.anyEdge)
        session.simulate(.top, from: 0.5, travel: 0.15)
        precondition(!session.draggingDemo && session.previewAction == nil)
        session.focusApplication(chrome)
        precondition(!session.profileMuted && session.anyEdge)

        // Reset only the selected app. Its exclusion, the active app and the
        // shared preferences must survive a relaunch.
        session.beginEditing(preview)
        session.resetOptions()
        session.endEditing()
        let reset = Session(defaults: store)
        precondition(reset.automatic && !reset.previewPinned && reset.selectedID == nil)
        precondition(reset.profiles[preview]?.enabled == false && reset.profiles[preview]?.gestures == common)
        precondition(reset.profiles[preview]?.mappings == corners && reset.profiles[chrome] == first.profiles[chrome])
        precondition(reset.baseGestures == common && reset.baseMappings == corners && reset.feel == feel)
        precondition(reset.savedEdges == EdgePreset.fine.options && reset.wantsPointer && !reset.showsHUD)
        reset.focusApplication(preview)
        precondition(reset.profileMuted)
        reset.setProfileEnabled(preview, enabled: true)
        precondition(!reset.profileMuted && reset.anyEdge)

        reset.focusApplication(chrome)
        precondition(!reset.addProfile(id: chrome, name: "Duplicate", template: .disabled))
        precondition(!reset.addProfile(id: "bad/id", name: "Invalid", template: .inherit))
        precondition(reset.addProfile(id: other, name: "Other", template: .inherit))
        precondition(reset.profiles[other]?.gestures == common && reset.profiles[other]?.mappings == corners)
        precondition(Session(defaults: store).profiles == reset.profiles)
        reset.beginEditing(other)
        reset.endEditing()
        reset.removeProfile(other)
        precondition(!reset.previewPinned && reset.selectedID == nil && reset.inputProfile?.bundleID == chrome)
        reset.removeProfile(chrome)
        precondition(reset.inputProfile == nil && reset.gestures == common && reset.mappings == corners)
        for id in Array(reset.profiles.keys) { reset.removeProfile(id) }
        let cleared = Session(defaults: store)
        cleared.installStarters(apps)
        precondition(cleared.profiles.isEmpty && cleared.gestures == common && cleared.mappings == corners)
        precondition(cleared.mode == .practice && !cleared.connected && Session.listening == nil)
    }
}
