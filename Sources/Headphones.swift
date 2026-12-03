import Foundation
import SwiftUI

enum SoundMode: String, CaseIterable, Identifiable {
    case nc = "Noise Cancel", ambient = "Ambient", off = "Off"
    var id: String { rawValue }
}

struct EQPreset: Identifiable, Hashable { let code: UInt8; let name: String; var id: UInt8 { code } }
let eqPresets: [EQPreset] = [
    .init(code: 0x00, name: "Off"), .init(code: 0x10, name: "Bright"), .init(code: 0x11, name: "Excited"),
    .init(code: 0x12, name: "Mellow"), .init(code: 0x13, name: "Relaxed"), .init(code: 0x14, name: "Vocal"),
    .init(code: 0x15, name: "Treble Boost"), .init(code: 0x16, name: "Bass Boost"), .init(code: 0x17, name: "Speech"),
    .init(code: 0xA0, name: "Manual"), .init(code: 0xA1, name: "Custom 1"), .init(code: 0xA2, name: "Custom 2"),
]
let eqBandNames = ["Clear Bass", "400", "1k", "2.5k", "6.3k", "16k"]

struct AutoOff: Identifiable, Hashable { let c0: UInt8; let c1: UInt8; let name: String; var id: String { name } }
let autoOffOptions: [AutoOff] = [
    // XM4 (fw 2.7.1) ignores the timed options (5 min / 30 min / 1 h / 3 h); tested 2026-12-02.
    .init(c0: 0x11, c1: 0x00, name: "Never"), .init(c0: 0x10, c1: 0x00, name: "When taken off"),
]

final class Headphones: ObservableObject {
    let conn = MDRConnection()

    @Published var connected = false
    @Published var name: String?
    @Published var battery: Int?
    @Published var charging = false
    @Published var firmware: String?
    @Published var unsupportedName: String?   // Sony headphones found, but a model this app can't control

    @Published var mode: SoundMode = .nc
    @Published var ambientLevel: Double = 10
    @Published var voiceFocus = false

    @Published var eqPreset: UInt8 = 0
    @Published var eqBands: [Double] = Array(repeating: 0, count: 6)   // -10...10, [0] = Clear Bass

    @Published var speakToChat = false
    @Published var s2cSensitivity: UInt8 = 0  // 0 auto, 1 high, 2 low
    @Published var s2cTimeout: UInt8 = 1      // 0 short, 1 standard, 2 long, 3 off
    @Published var s2cFocus = false

    @Published var dsee = false
    @Published var autoOff: String = "Never"
    @Published var pauseWhenOff = false
    @Published var touch = true
    @Published var voicePrompts = true
    @Published var optimizing = false
    @Published var pressure: Double?

    private var timer: Timer?

    init() {
        conn.onState = { [weak self] ok, name in
            guard let self else { return }
            self.connected = ok; self.name = name
            if ok || name == nil { self.unsupportedName = nil }
            if ok { self.conn.send([0x00, 0x00]); self.refresh() }
        }
        conn.onMessage = { [weak self] t, p in self?.parse(t, p) }
        conn.onUnsupported = { [weak self] name in self?.unsupportedName = name }
        log("--- app start")
        conn.connect()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        if !conn.isOpen && tickCount % 5 == 0 { conn.connect() }
    }

    func refresh() {
        for p: [UInt8] in [[0x04, 0x02], [0x10, 0x00], [0x66, 0x02], [0x56, 0x01], [0xF6, 0x05], [0xFA, 0x05],
                           [0xE6, 0x02], [0xF6, 0x04], [0xF6, 0x03], [0xD6, 0xD2], [0x86, 0x01]] {
            conn.send(p)
        }
        conn.send([0x46, 0x01, 0x01], type: .cmd2)
    }

    // MARK: setters

    func sendSound() {
        let x: UInt8 = mode == .off ? 0x00 : 0x11
        let m: UInt8 = mode == .nc ? 0x02 : 0x00
        let lvl: UInt8 = mode == .nc ? 0 : UInt8(ambientLevel.rounded())
        conn.send([0x68, 0x02, x, 0x02, m, 0x01, voiceFocus ? 1 : 0, lvl])
    }
    func sendEQPreset() { conn.send([0x58, 0x01, eqPreset, 0x00]) }
    func sendEQBands() { conn.send([0x58, 0x01, 0xFF, 0x06] + eqBands.map { UInt8(Int($0.rounded()) + 10) }) }
    func sendSpeakToChat() { conn.send([0xF8, 0x05, 0x01, speakToChat ? 1 : 0]) }
    func sendS2CConfig() { conn.send([0xFC, 0x05, 0x00, s2cSensitivity, s2cFocus ? 1 : 0, s2cTimeout]) }
    func sendDSEE() { conn.send([0xE8, 0x02, 0x00, dsee ? 1 : 0]) }
    func sendAutoOff() {
        guard let o = autoOffOptions.first(where: { $0.name == autoOff }) else { return }
        conn.send([0xF8, 0x04, 0x01, o.c0, o.c1])
    }
    func sendPauseWhenOff() { conn.send([0xF8, 0x03, 0x00, pauseWhenOff ? 1 : 0]) }
    func sendTouch() { conn.send([0xD8, 0xD2, 0x01, touch ? 1 : 0]) }
    func sendVoicePrompts() { conn.send([0x48, 0x01, 0x01, voicePrompts ? 1 : 0], type: .cmd2) }
    func startOptimizer() { optimizing = true; conn.send([0x84, 0x01, 0x00, 0x01]) }
    func cancelOptimizer() { optimizing = false; conn.send([0x84, 0x01, 0x00, 0x00]) }

    // MARK: parse

    private func parse(_ t: MsgType, _ p: [UInt8]) {
        guard let c = p.first else { return }
        if t == .cmd2 {
            if (c == 0x47 || c == 0x49), p.count >= 4, p[1] == 0x01, p[2] == 0x01 { voicePrompts = p[3] == 1 }
            return
        }
        switch c {
        case 0x05 where p.count >= 3 && p[1] == 0x02:
            let n = Int(p[2]); if p.count >= 3 + n { firmware = String(bytes: p[3..<(3 + n)], encoding: .ascii) }
        case 0x11, 0x13:
            if p.count >= 4 { battery = Int(p[2]); charging = p[3] == 1 }
        case 0x67, 0x69:
            guard p.count >= 8 else { break }
            if p[2] == 0 { mode = .off }
            else if p[3] == 0x02 { mode = p[4] == 0 ? .ambient : .nc }   // 1 = wind reduction, show as NC
            else { mode = p[4] == 0 ? .ambient : .nc }
            voiceFocus = p[6] == 1
            if mode != .nc && p[7] > 0 { ambientLevel = Double(p[7]) }
        case 0x57, 0x59:
            guard p.count >= 10 else { break }
            eqPreset = p[2]
            eqBands = (4..<10).map { Double(Int(p[$0]) - 10) }
        case 0xF7, 0xF9:
            guard p.count >= 4 else { break }
            switch p[1] {
            case 0x03: pauseWhenOff = p[3] == 1
            // After a SET the XM4 sends F9 05 01 <value> then F9 05 02 00 ("done"); ignore the second.
            case 0x05 where p[2] != 0x02: speakToChat = p[3] == 1
            case 0x04 where p.count >= 5:
                autoOff = autoOffOptions.first(where: { $0.c0 == p[3] && $0.c1 == p[4] })?.name ?? autoOff
            default: break
            }
        case 0xFB, 0xFD:
            if p.count >= 6, p[1] == 0x05 { s2cSensitivity = p[3]; s2cFocus = p[4] == 1; s2cTimeout = p[5] }
        case 0xE7, 0xE9:
            if p.count >= 4, p[1] == 0x02 { dsee = p[3] == 1 }
        case 0xD7, 0xD9:
            if p.count >= 4, p[1] == 0xD2 { touch = p[3] == 1 }
        case 0x85:
            if p.count >= 4 { log("optimizer status \(p[3])"); if p[3] == 0 { optimizing = false } }
        case 0x87, 0x89:
            if p.count >= 6 { pressure = Double(p[5]) / 10 }
        default: break
        }
    }

    func stateSummary() -> String {
        "connected=\(connected) fw=\(firmware ?? "-") battery=\(battery.map(String.init) ?? "-") charging=\(charging) mode=\(mode.rawValue) ambient=\(Int(ambientLevel)) focus=\(voiceFocus) eq=\(String(format: "%02X", eqPreset)) bands=\(eqBands.map { Int($0) }) s2c=\(speakToChat) s2cSens=\(s2cSensitivity) s2cTimeout=\(s2cTimeout) s2cFocus=\(s2cFocus) dsee=\(dsee) autoOff=\(autoOff) pause=\(pauseWhenOff) touch=\(touch) voice=\(voicePrompts) pressure=\(pressure.map { String($0) } ?? "-")"
    }
}
