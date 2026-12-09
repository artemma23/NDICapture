import Carbon.HIToolbox
import CryptoKit
import Foundation
import Network

// MARK: - OSC

enum OSCArg {
    case int(Int32), float(Float), string(String), bool(Bool)

    var number: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .float(let f): return Double(f)
        case .bool(let b): return b ? 1 : 0
        case .string(let s): return Double(s.replacingOccurrences(of: ",", with: "."))
        }
    }

    var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// Parses a value typed by the user: "1" → int, "0.5" → float, "true" → bool, else string.
    static func from(text: String) -> OSCArg? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if let i = Int32(t) { return .int(i) }
        if let f = Float(t.replacingOccurrences(of: ",", with: ".")) { return .float(f) }
        if t.lowercased() == "true" { return .bool(true) }
        if t.lowercased() == "false" { return .bool(false) }
        return .string(t)
    }
}

struct OSCMessage {
    let address: String
    let args: [OSCArg]

    /// Buttons in Resolume/TouchOSC send 1 on press and 0 on release — react to press only.
    var isPress: Bool {
        guard let first = args.first else { return true }
        return (first.number ?? 1) > 0.5
    }
}

enum OSC {
    private static func paddedString(_ s: String) -> Data {
        var d = Data(s.utf8)
        d.append(0)
        while d.count % 4 != 0 { d.append(0) }
        return d
    }

    static func encode(_ m: OSCMessage) -> Data {
        var tags = ","
        var payload = Data()
        for a in m.args {
            switch a {
            case .int(let i):
                tags += "i"
                withUnsafeBytes(of: i.bigEndian) { payload.append(contentsOf: $0) }
            case .float(let f):
                tags += "f"
                withUnsafeBytes(of: f.bitPattern.bigEndian) { payload.append(contentsOf: $0) }
            case .string(let s):
                tags += "s"
                payload.append(paddedString(s))
            case .bool(let b):
                tags += b ? "T" : "F"
            }
        }
        var d = paddedString(m.address)
        d.append(paddedString(tags))
        d.append(payload)
        return d
    }

    static func parse(_ data: Data) -> [OSCMessage] {
        let b = [UInt8](data)
        return parse(b, 0, b.count, depth: 0)
    }

    private static func readString(_ b: [UInt8], _ i: inout Int, _ end: Int) -> String? {
        guard i < end else { return nil }
        var j = i
        while j < end && b[j] != 0 { j += 1 }
        guard j < end else { return nil }
        let s = String(decoding: b[i..<j], as: UTF8.self)
        i = (j + 4) & ~3
        return s
    }

    private static func readU32(_ b: [UInt8], _ i: inout Int, _ end: Int) -> UInt32? {
        guard i + 4 <= end else { return nil }
        let v = UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
        i += 4
        return v
    }

    private static func readU64(_ b: [UInt8], _ i: inout Int, _ end: Int) -> UInt64? {
        guard let hi = readU32(b, &i, end), let lo = readU32(b, &i, end) else { return nil }
        return UInt64(hi) << 32 | UInt64(lo)
    }

    private static func parse(_ b: [UInt8], _ start: Int, _ end: Int, depth: Int) -> [OSCMessage] {
        guard depth < 8 else { return [] }
        var i = start
        guard let addr = readString(b, &i, end) else { return [] }
        if addr == "#bundle" {
            i += 8   // time tag
            var out: [OSCMessage] = []
            while i + 4 <= end {
                guard let size = readU32(b, &i, end) else { break }
                let e = min(end, i + Int(size))
                out += parse(b, i, e, depth: depth + 1)
                i = e
            }
            return out
        }
        var args: [OSCArg] = []
        if i < end, let tags = readString(b, &i, end), tags.hasPrefix(",") {
            for t in tags.dropFirst() {
                switch t {
                case "i": if let v = readU32(b, &i, end) { args.append(.int(Int32(bitPattern: v))) }
                case "f": if let v = readU32(b, &i, end) { args.append(.float(Float(bitPattern: v))) }
                case "d": if let v = readU64(b, &i, end) { args.append(.float(Float(Double(bitPattern: v)))) }
                case "h": if let v = readU64(b, &i, end) { args.append(.int(Int32(truncatingIfNeeded: Int64(bitPattern: v)))) }
                case "s": if let s = readString(b, &i, end) { args.append(.string(s)) }
                case "T": args.append(.bool(true))
                case "F": args.append(.bool(false))
                default: break
                }
            }
        }
        return [OSCMessage(address: addr, args: args)]
    }
}

/// UDP OSC listener (Resolume, TouchOSC, Companion → NDI Capture).
final class OSCServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "ndicapture.osc")
    var onMessage: ((OSCMessage) -> Void)?

    func start(port: UInt16) throws {
        stop()
        guard let p = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.udp
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params, on: p)
        l.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            self.receive(c)
        }
        l.start(queue: queue)
        listener = l
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            if let data, !data.isEmpty {
                let msgs = OSC.parse(data)
                DispatchQueue.main.async { msgs.forEach { self?.onMessage?($0) } }
            }
            if error == nil { self?.receive(c) } else { c.cancel() }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}

/// UDP OSC sender (NDI Capture → Resolume).
final class OSCSender {
    private var conn: NWConnection?
    private var key = ""

    func send(host: String, port: Int, _ m: OSCMessage) {
        let k = "\(host):\(port)"
        if conn == nil || key != k {
            conn?.cancel()
            guard let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return }
            let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .udp)
            c.start(queue: .global(qos: .userInitiated))
            conn = c
            key = k
        }
        conn?.send(content: OSC.encode(m), completion: .contentProcessed { _ in })
    }
}

// MARK: - vMix (HTTP Web API, port 8088 by default)

final class VMixClient {
    func call(host: String, port: Int, function: String?, params: [(String, String)] = [],
              completion: ((Result<String, Error>) -> Void)? = nil) {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = host
        comps.port = port
        comps.path = "/api/"
        var items: [URLQueryItem] = []
        if let function { items.append(URLQueryItem(name: "Function", value: function)) }
        items += params.map { URLQueryItem(name: $0.0, value: $0.1) }
        if !items.isEmpty { comps.queryItems = items }
        // vMix wants "|" etc. percent-encoded.
        comps.percentEncodedQuery = comps.percentEncodedQuery?
            .replacingOccurrences(of: "|", with: "%7C")
            .replacingOccurrences(of: "+", with: "%2B")
        guard let url = comps.url else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        URLSession.shared.dataTask(with: req) { data, _, error in
            let result: Result<String, Error>
            if let error { result = .failure(error) } else { result = .success(String(decoding: data ?? Data(), as: UTF8.self)) }
            DispatchQueue.main.async { completion?(result) }
        }.resume()
    }

    /// Adds this Mac's NDI source as a vMix input unless an input with that name already exists.
    func addNDIInputIfMissing(host: String, port: Int, ndiName: String, done: @escaping (String) -> Void) {
        call(host: host, port: port, function: nil) { [weak self] r in
            switch r {
            case .failure(let e):
                done(tr("vMix недоступний: \(e.localizedDescription)", "vMix unreachable: \(e.localizedDescription)"))
            case .success(let xml):
                let escaped = ndiName
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                if xml.contains(ndiName) || xml.contains(escaped) {
                    done(tr("vMix: вхід «\(ndiName)» уже є", "vMix: input “\(ndiName)” already exists"))
                    return
                }
                self?.call(host: host, port: port, function: "AddInput", params: [("Value", "NDI|\(ndiName)")]) { r2 in
                    switch r2 {
                    case .success: done(tr("vMix: додано вхід «\(ndiName)»", "vMix: added input “\(ndiName)”"))
                    case .failure(let e): done(tr("vMix: не вдалося додати вхід — \(e.localizedDescription)", "vMix: could not add input — \(e.localizedDescription)"))
                    }
                }
            }
        }
    }
}

// MARK: - OBS (obs-websocket v5, built into OBS 28+)

final class OBSClient: ObservableObject {
    @Published var state = tr("Не підключено", "Not connected")
    @Published var connected = false
    @Published var scenes: [String] = []

    private var task: URLSessionWebSocketTask?
    private var password = ""
    private var pending: [String: ([String: Any]?) -> Void] = [:]
    private var queued: [(String, [String: Any], (([String: Any]?) -> Void)?)] = []

    func connect(host: String, port: Int, password: String) {
        disconnect()
        self.password = password
        guard let url = URL(string: "ws://\(host):\(port)") else { state = tr("Невірна адреса", "Invalid address"); return }
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        state = tr("Підключення…", "Connecting…")
        t.resume()
        receive(t)
    }

    func disconnect() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        connected = false
        pending.removeAll()
        state = tr("Не підключено", "Not connected")
    }

    func setScene(_ name: String) {
        guard !name.isEmpty else { return }
        request("SetCurrentProgramScene", ["sceneName": name])
    }

    func request(_ type: String, _ data: [String: Any] = [:], _ cb: (([String: Any]?) -> Void)? = nil) {
        guard connected else { queued.append((type, data, cb)); return }
        let id = UUID().uuidString
        if let cb { pending[id] = cb }
        send(op: 6, ["requestType": type, "requestId": id, "requestData": data])
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.task === t else { return }
                switch result {
                case .failure(let e):
                    self.connected = false
                    self.task = nil
                    let reason = t.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    if reason.lowercased().contains("auth") {
                        self.state = tr("OBS: невірний пароль", "OBS: wrong password")
                    } else {
                        self.state = "OBS: \(reason.isEmpty ? e.localizedDescription : reason)"
                    }
                case .success(let msg):
                    switch msg {
                    case .string(let s): self.handle(s)
                    case .data(let d): self.handle(String(decoding: d, as: UTF8.self))
                    @unknown default: break
                    }
                    self.receive(t)
                }
            }
        }
    }

    private func handle(_ s: String) {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any],
              let op = obj["op"] as? Int,
              let d = obj["d"] as? [String: Any] else { return }
        switch op {
        case 0: // Hello
            var ident: [String: Any] = ["rpcVersion": 1]
            if let auth = d["authentication"] as? [String: Any],
               let challenge = auth["challenge"] as? String,
               let salt = auth["salt"] as? String {
                let secret = Self.b64sha(password + salt)
                ident["authentication"] = Self.b64sha(secret + challenge)
            }
            send(op: 1, ident)
        case 2: // Identified
            connected = true
            state = tr("OBS підключено", "OBS connected")
            let q = queued
            queued.removeAll()
            q.forEach { request($0.0, $0.1, $0.2) }
            request("GetSceneList") { [weak self] r in
                let list = (r?["scenes"] as? [[String: Any]])?.compactMap { $0["sceneName"] as? String } ?? []
                self?.scenes = list.reversed()
            }
        case 7: // RequestResponse
            if let id = d["requestId"] as? String, let cb = pending.removeValue(forKey: id) {
                let ok = (d["requestStatus"] as? [String: Any])?["result"] as? Bool ?? false
                cb(ok ? (d["responseData"] as? [String: Any] ?? [:]) : nil)
            }
        default:
            break
        }
    }

    private func send(op: Int, _ d: [String: Any]) {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: ["op": op, "d": d]),
              let s = String(data: data, encoding: .utf8) else { return }
        task.send(.string(s)) { _ in }
    }

    private static func b64sha(_ s: String) -> String {
        Data(SHA256.hash(data: Data(s.utf8))).base64EncodedString()
    }
}

// MARK: - Global hotkeys

final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var refs: [EventHotKeyRef] = []
    fileprivate var actions: [UInt32: () -> Void] = [:]
    private var handlerInstalled = false

    /// keyCode: kVK_* ; modifiers: cmdKey | optionKey | controlKey | shiftKey
    func register(id: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        installHandler()
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x4E44_4943), id: id)  // 'NDIC'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs.append(ref) }
        actions[id] = action
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeyCenter.shared.actions[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
