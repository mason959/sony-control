import SwiftUI

@main
struct SonyControlApp: App {
    @StateObject private var hp = Headphones()
    var body: some Scene {
        MenuBarExtra {
            ControlView().environmentObject(hp)
        } label: {
            Image(systemName: hp.connected ? "headphones" : "headphones.slash")
        }
        .menuBarExtraStyle(.window)
    }
}

struct ControlView: View {
    @EnvironmentObject var hp: Headphones
    @State private var showEQ = false
    @State private var showMore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if hp.connected {
                soundSection
                Divider()
                eqSection
                Divider()
                Toggle("Speak-to-chat", isOn: binding(\.speakToChat, hp.sendSpeakToChat))
                Divider()
                moreSection
            } else if let n = hp.unsupportedName {
                Text("Found \(n), but this model isn't supported. Sony Control works with the WH-1000XM4 and similar models from that generation.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Connect your headphones to this Mac in Bluetooth settings. The app finds them on its own.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Try again") { hp.conn.connect() }
            }
            Divider()
            HStack {
                if let fw = hp.firmware { Text("Firmware \(fw)").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.borderless).font(.caption)
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    var header: some View {
        HStack {
            Image(systemName: "headphones").font(.title2)
            Text(hp.name ?? "Sony headphones").font(.headline)
            Spacer()
            if let b = hp.battery {
                Label("\(b)%", systemImage: hp.charging ? "battery.100.bolt" : batteryIcon(b))
                    .font(.callout).foregroundStyle(b <= 20 ? .red : .primary)
            }
        }
    }

    func batteryIcon(_ b: Int) -> String {
        b > 85 ? "battery.100" : b > 60 ? "battery.75" : b > 35 ? "battery.50" : b > 10 ? "battery.25" : "battery.0"
    }

    var soundSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: binding(\.mode, hp.sendSound)) {
                ForEach(SoundMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if hp.mode == .ambient {
                HStack {
                    Text("Level").font(.callout)
                    Slider(value: $hp.ambientLevel, in: 1...20, step: 1) { editing in if !editing { hp.sendSound() } }
                    Text("\(Int(hp.ambientLevel))").font(.callout.monospacedDigit()).frame(width: 22)
                }
                Toggle("Voice focus", isOn: binding(\.voiceFocus, hp.sendSound))
            }
        }
    }

    var eqSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Equalizer")
                Spacer()
                Picker("", selection: binding(\.eqPreset, hp.sendEQPreset)) {
                    ForEach(eqPresets) { Text($0.name).tag($0.code) }
                }
                .labelsHidden().frame(width: 140)
            }
            DisclosureGroup("Adjust bands", isExpanded: $showEQ) {
                ForEach(0..<6, id: \.self) { i in
                    HStack {
                        Text(eqBandNames[i]).font(.caption).frame(width: 64, alignment: .leading)
                        Slider(value: $hp.eqBands[i], in: -10...10, step: 1) { editing in if !editing { hp.sendEQBands() } }
                        Text(String(format: "%+d", Int(hp.eqBands[i]))).font(.caption.monospacedDigit()).frame(width: 26)
                    }
                }
                Button("Reset to flat") { hp.eqBands = Array(repeating: 0, count: 6); hp.sendEQBands() }
                    .font(.caption)
            }
            .font(.callout)
        }
    }

    var moreSection: some View {
        DisclosureGroup("More settings", isExpanded: $showMore) {
            VStack(alignment: .leading, spacing: 8) {
                if hp.speakToChat {
                    Picker("Speak-to-chat sensitivity", selection: binding(\.s2cSensitivity, hp.sendS2CConfig)) {
                        Text("Auto").tag(UInt8(0)); Text("High").tag(UInt8(1)); Text("Low").tag(UInt8(2))
                    }
                    Picker("Music resumes after", selection: binding(\.s2cTimeout, hp.sendS2CConfig)) {
                        Text("Short").tag(UInt8(0)); Text("Standard").tag(UInt8(1))
                        Text("Long").tag(UInt8(2)); Text("Never on its own").tag(UInt8(3))
                    }
                }
                Toggle("DSEE Extreme (upscale music)", isOn: binding(\.dsee, hp.sendDSEE))
                Toggle("Pause when taken off", isOn: binding(\.pauseWhenOff, hp.sendPauseWhenOff))
                // Touch controls toggle removed: XM4 ignores the off command (tested 2026-12-02).
                Toggle("Voice prompts", isOn: binding(\.voicePrompts, hp.sendVoicePrompts))
                Picker("Auto power off", selection: binding(\.autoOff, hp.sendAutoOff)) {
                    ForEach(autoOffOptions) { Text($0.name).tag($0.name) }
                }
                HStack {
                    Button(hp.optimizing ? "Optimizing… (cancel)" : "Optimize noise canceling") {
                        hp.optimizing ? hp.cancelOptimizer() : hp.startOptimizer()
                    }
                    if let p = hp.pressure { Text(String(format: "%.1f atm", p)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .padding(.top, 6)
        }
        .font(.callout)
    }

    // Binding that sends to the headphones when the user changes it.
    func binding<T>(_ kp: ReferenceWritableKeyPath<Headphones, T>, _ send: @escaping () -> Void) -> Binding<T> {
        Binding(get: { hp[keyPath: kp] }, set: { hp[keyPath: kp] = $0; send() })
    }
}
