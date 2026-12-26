import SwiftUI
import EdgeCore

extension ActiveBand {
    var name: String {
        switch self {
        case .all: "Entire edge"
        case .lowerThree: "Bottom 75%"
        case .lowerHalf: "Bottom half"
        case .lowerQuarter: "Bottom quarter"
        case .upperThree: "Top 75%"
        case .upperHalf: "Top half"
        case .upperQuarter: "Top quarter"
        }
    }
}

extension Session {
    func toggle(_ path: WritableKeyPath<Feel, Bool>) -> Binding<Bool> {
        Binding(get: { self.feel[keyPath: path] }, set: { self.changeFeel(path, to: $0) })
    }
}

private struct TableRule: View {
    var outer = false

    var body: some View {
        Rectangle()
            .fill(outer ? Color.ink.opacity(0.72) : Color.rule)
            .frame(height: outer ? 1 : 0.5)
            .accessibilityHidden(true)
    }
}

private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
                .font(.roman(16))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 37)
    }
}

private extension SideFingers {
    var label: String {
        switch self {
        case .one: "One finger"
        case .two: "Two fingers"
        case .both: "Both"
        }
    }

    var hint: String {
        switch self {
        case .one: "Slide one finger along either side. Two fingers scroll normally."
        case .two: "Stack two fingers vertically on the same side and slide together. One finger moves the pointer."
        case .both: "Swipe with one finger or slide two fingers together, one above the other."
        }
    }
}

struct FeelPanel: View {
    @ObservedObject var model: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TableRule(outer: true)
            HStack(spacing: 12) {
                Text("Swipe start area")
                    .font(.boldRoman(16))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Picker("Swipe start area", selection: Binding(get: { model.feel.band },
                    set: { model.changeBand($0) })) {
                    ForEach(ActiveBand.allCases, id: \.self) { band in
                        Text(band.name).tag(band)
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .fixedSize()
            }
            .frame(minHeight: 42)
            Text("Choose where swipes can start on the left and right edges. The top, bottom and corners stay the same.")
                .font(.roman(15))
                .foregroundStyle(Color.soft)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 9)
            TableRule()
            Text("Side swipes")
                .font(.boldRoman(16)).padding(.top, 9)
            TypeTabs(labels: SideFingers.allCases.map(\.label),
                     selected: SideFingers.allCases.firstIndex(of: model.feel.sideFingers)) { index in
                model.changeSideFingers(SideFingers.allCases[index])
            }
            .padding(.vertical, 7)
            Text(!model.wantsPointer && model.feel.sideFingers != .one
                 ? "Turn on pointer protection in General to use two fingers."
                 : model.feel.sideFingers.hint)
                .font(.roman(15)).foregroundStyle(Color.soft)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 9)
            TableRule()
            SwitchRow(title: "Require Fn or Control to start a swipe", isOn: model.toggle(\.gated))
            SwitchRow(title: "Precision mode (quarter speed)", isOn: model.toggle(\.precision))
            SwitchRow(title: "Scale corners with edge width", isOn: model.toggle(\.linkedCorners))
            TableRule()
            Toggle(isOn: model.toggle(\.haptics)) {
                HStack {
                    Text("Haptic feedback")
                    Spacer()
                    Text("Light ticks every 5%").font(.italicRoman(15)).foregroundStyle(Color.soft)
                }
            }
            .frame(minHeight: 37)
            .accessibilityLabel("Haptic feedback")
            .accessibilityHint("Feel light ticks while adjusting levels or triggering commands.")
            .help("Feel a tick on the first change and about every five percentage points after that. Fast swipes skip ticks.")
            SwitchRow(title: "Use macOS volume and brightness indicators", isOn: model.toggle(\.nativeHUD))
                .disabled(!model.showsHUD)
            TableRule(outer: true)
            Text("For finer adjustments, hold Shift and Option while swiping.")
                .font(.italicRoman(15))
                .foregroundStyle(Color.soft)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .font(.roman(16))
        .foregroundStyle(Color.ink)
    }
}

struct DevicePanel: View {
    @ObservedObject var model: Session
    @State private var keyLight: Double?
    @State private var night: Bool?
    @State private var language: String?
    @State private var mic: Microphone.State?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TableRule(outer: true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                GridRow {
                    Text("Device or feature")
                        .frame(width: 211, alignment: .leading)
                    Text("Status").frame(width: 150, alignment: .leading)
                    Button("Refresh") {
                        model.restart()
                        check()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.wave)
                    .font(.roman(16))
                    .frame(width: 61, alignment: .trailing)
                    .help("Refresh devices")
                    .accessibilityLabel("Refresh devices")
                    .gridColumnAlignment(.trailing)
                }
                .font(.boldRoman(16))
                .frame(minHeight: 36)
                TableRule().gridCellUnsizedAxes(.horizontal)
                device("Built-in trackpad", bit: 4)
                device("Magic Trackpad", bit: 1, toggle: \.external)
                device("Magic Mouse", bit: 2, toggle: \.mouse)
                TableRule().gridCellUnsizedAxes(.horizontal)
                reading("Keyboard backlight", keyLight.map { "\(Int(($0 * 100).rounded()))%" }, "Unsupported")
                reading("Night Shift", night.map { $0 ? "On" : "Off" }, "Unavailable")
                reading("Microphone", (model.mic ?? mic).map { $0.muted ? "Muted" : "Unmuted" }, "No mute control")
            }
            TableRule()
            SwitchRow(title: "Show a menu bar icon when a muted mic is in use", isOn: model.toggle(\.micMarker))
            TableRule(outer: true)
            Text(language ?? "Apple Intelligence is ready.")
                .font(.italicRoman(15))
                .foregroundStyle(language == nil ? Color.good : Color.sun)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .font(.roman(16))
        .foregroundStyle(Color.ink)
        .onAppear { check() }
    }

    private func check() {
        keyLight = Lighting.keyboard()
        night = Lighting.nightShift()
        language = Rewrite.unavailable
        mic = Microphone.current()
    }

    private func device(_ title: String, bit: Int32, toggle: WritableKeyPath<Feel, Bool>? = nil) -> some View {
        let enabled = toggle.map { model.feel[keyPath: $0] } ?? true
        let connected = enabled && model.devices & bit != 0
        let inactive = model.mode == .paused ? "Paused" : "Not found"
        return GridRow {
            Text(title)
            Text(connected ? "Connected" : (enabled ? inactive : "Off"))
                .foregroundStyle(connected ? Color.good : Color.soft)
            if let toggle {
                Toggle(title, isOn: model.toggle(toggle)).labelsHidden()
            }
        }
        .frame(minHeight: 34)
    }

    private func reading(_ title: String, _ value: String?, _ unavailable: String) -> some View {
        GridRow {
            Text(title)
            Text(value ?? unavailable)
                .foregroundStyle(value == nil ? Color.soft : Color.ink)
                .gridCellColumns(2)
                .gridCellAnchor(.leading)
        }
        .frame(minHeight: 34)
    }
}
