import Foundation
import IOBluetooth

// Sony "MDR" protocol over Bluetooth RFCOMM (V1, used by WH-1000XM3/XM4).
// Frame: 3E | escape(type, seq, len32be, payload, checksum) | 3C

enum MsgType: UInt8 { case ack = 0x01, cmd1 = 0x0C, cmd2 = 0x0E }

let sonyServiceUUID = "96CC203E-5068-46AD-B32D-E316F5E069BA"

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

let logURL: URL = {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
    return dir.appendingPathComponent("SonyControl.log")
}()

// Small local log for troubleshooting. Nothing leaves the Mac; the file is reset once it passes 1 MB.
func log(_ s: String) {
    if let size = (try? FileManager.default.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 1_000_000 {
        try? FileManager.default.removeItem(at: logURL)
    }
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.data(using: .utf8)!.write(to: logURL)
    }
}

func buildFrame(type: UInt8, seq: UInt8, payload: [UInt8]) -> [UInt8] {
    let n = UInt32(payload.count)
    var body: [UInt8] = [type, seq, UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + payload
    body.append(UInt8(body.reduce(0) { ($0 + Int($1)) & 0xFF }))
    var out: [UInt8] = [0x3E]
    for b in body {
        if b == 0x3C || b == 0x3D || b == 0x3E { out += [0x3D, b & 0xEF] } else { out.append(b) }
    }
    out.append(0x3C)
    return out
}

final class MDRConnection: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private(set) var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var rx: [UInt8] = []
    private var seq: UInt8 = 0
    private var queue: [(MsgType, [UInt8])] = []
    private var inFlight: (MsgType, [UInt8])?
    private var retryTimer: Timer?
    private var retries = 0
    private var connecting = false

    var onMessage: ((MsgType, [UInt8]) -> Void)?
    var onState: ((Bool, String?) -> Void)?   // connected, device name
    var onUnsupported: ((String?) -> Void)?   // device name
    private var unsupported: Set<String> = []  // addresses of headphones that don't answer this protocol
    var isOpen: Bool { channel?.isOpen() ?? false }

    func findDevice() -> IOBluetoothDevice? {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let sony = paired.filter { d in
            let n = d.name ?? ""
            return n.hasPrefix("WH-") || n.hasPrefix("WF-") || n.hasPrefix("LE_WH-")
        }
        return sony.first(where: { $0.isConnected() }) ?? nil
    }

    func connect() {
        if isOpen || connecting { return }
        guard let dev = findDevice() else { onState?(false, nil); return }
        // Newer models (WH-1000XM5 and later) use a different command set this app doesn't speak.
        let name = dev.name ?? ""
        if name.contains("XM5") || name.contains("XM6") || unsupported.contains(dev.addressString ?? "") {
            onUnsupported?(dev.name); onState?(false, dev.name); return
        }
        device = dev
        connecting = true
        let u = UUID(uuidString: sonyServiceUUID)!.uuid
        let bytes = withUnsafeBytes(of: u) { Array($0) }
        let sdpUUID = IOBluetoothSDPUUID(bytes: bytes, length: 16)
        if let rec = dev.getServiceRecord(for: sdpUUID) {
            open(rec)
        } else {
            log("no cached SDP record, querying")
            dev.performSDPQuery(self, uuids: [sdpUUID as Any])
        }
    }

    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        let u = UUID(uuidString: sonyServiceUUID)!.uuid
        let bytes = withUnsafeBytes(of: u) { Array($0) }
        if let rec = device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: bytes, length: 16)) {
            open(rec)
        } else {
            log("Sony service not found on device (status \(status))")
            connecting = false
            unsupported.insert(device.addressString ?? "")
            onUnsupported?(device.name)
            onState?(false, device.name)
        }
    }

    private func open(_ rec: IOBluetoothSDPServiceRecord) {
        var chID: BluetoothRFCOMMChannelID = 0
        guard rec.getRFCOMMChannelID(&chID) == kIOReturnSuccess, let dev = device else {
            log("no RFCOMM channel id"); connecting = false; return
        }
        log("opening RFCOMM channel \(chID) on \(dev.name ?? "?")")
        var ch: IOBluetoothRFCOMMChannel?
        let r = dev.openRFCOMMChannelAsync(&ch, withChannelID: chID, delegate: self)
        if r != kIOReturnSuccess { log("open failed \(r)"); connecting = false; return }
        channel = ch
    }

    func rfcommChannelOpenComplete(_ ch: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        connecting = false
        if error != kIOReturnSuccess { log("open complete error \(error)"); channel = nil; onState?(false, device?.name); return }
        log("channel open")
        channel = ch
        seq = 0; rx = []; queue = []; inFlight = nil
        onState?(true, device?.name)
    }

    func rfcommChannelClosed(_ ch: IOBluetoothRFCOMMChannel!) {
        log("channel closed")
        channel = nil; inFlight = nil; queue = []; retryTimer?.invalidate()
        onState?(false, device?.name)
    }

    func disconnect() { channel?.close() }

    // MARK: send

    func send(_ payload: [UInt8], type: MsgType = .cmd1) {
        queue.append((type, payload))
        pump()
    }

    private func pump() {
        guard inFlight == nil, !queue.isEmpty, isOpen else { return }
        inFlight = queue.removeFirst()
        retries = 0
        transmitInFlight()
    }

    private func transmitInFlight() {
        guard let (t, p) = inFlight else { return }
        write(buildFrame(type: t.rawValue, seq: seq, payload: p))
        log("TX \(t == .cmd2 ? "C2" : "C1") seq\(seq): \(hex(p))")
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            guard let self, self.inFlight != nil else { return }
            self.retries += 1
            if self.retries > 2 { log("no ACK, dropping \(hex(p))"); self.inFlight = nil; self.pump() }
            else { self.transmitInFlight() }
        }
    }

    private func write(_ bytes: [UInt8]) {
        guard let ch = channel else { return }
        var b = bytes
        _ = b.withUnsafeMutableBytes { ch.writeSync($0.baseAddress, length: UInt16($0.count)) }
    }

    // MARK: receive

    func rfcommChannelData(_ ch: IOBluetoothRFCOMMChannel!, data ptr: UnsafeMutableRawPointer!, length: Int) {
        let bytes = Array(UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self), count: length))
        rx += bytes
        while let end = rx.firstIndex(of: 0x3C) {
            let raw = Array(rx[..<end]); rx.removeFirst(end + 1)
            guard let start = raw.lastIndex(of: 0x3E) else { continue }
            handle(unescape(Array(raw[(start + 1)...])))
        }
    }

    private func unescape(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []; var esc = false
        for x in b {
            if esc { out.append(x | 0x10); esc = false } else if x == 0x3D { esc = true } else { out.append(x) }
        }
        return out
    }

    private func handle(_ b: [UInt8]) {
        guard b.count >= 7 else { return }
        let len = Int(b[2]) << 24 | Int(b[3]) << 16 | Int(b[4]) << 8 | Int(b[5])
        guard b.count == len + 7 else { log("bad length \(hex(b))"); return }
        let sum = UInt8(b[0..<(6 + len)].reduce(0) { ($0 + Int($1)) & 0xFF })
        guard sum == b[6 + len] else { log("bad checksum \(hex(b))"); return }
        let t = b[0], s = b[1]
        let payload = Array(b[6..<(6 + len)])
        if t == MsgType.ack.rawValue {
            if s != seq { seq = s; retryTimer?.invalidate(); inFlight = nil; pump() }
            return
        }
        // ACK every command from the headphones
        write(buildFrame(type: MsgType.ack.rawValue, seq: 1 &- s, payload: []))
        guard let mt = MsgType(rawValue: t) else { return }
        log("RX \(mt == .cmd2 ? "C2" : "C1"): \(hex(payload))")
        onMessage?(mt, payload)
    }
}
