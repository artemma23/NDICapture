import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

/// UserDefaults keys (shared by @AppStorage in views and the controller).
enum K {
    static let ndiName = "ndiName", fpsIndex = "fpsIndex", customFPS = "customFPS", resIndex = "resIndex"
    static let showCursor = "showCursor", sourceID = "sourceID"
    static let ndiEnabled = "ndiEnabled", syphonEnabled = "syphonEnabled", syphonFlip = "syphonFlip", uyvy = "uyvy"
    static let cropL = "cropL", cropT = "cropT", cropR = "cropR", cropB = "cropB"
    static let audioEnabled = "audioEnabled", audioMode = "audioMode"
    static let masterVolume = "masterVolume", masterMuted = "masterMuted"
    static let appVolumes = "appVolumes", appEnabled = "appEnabled"
    static let oscInEnabled = "oscInEnabled", oscInPort = "oscInPort"
    static let resolumeEnabled = "resolumeEnabled", resolumeHost = "resolumeHost", resolumePort = "resolumePort"
    static let resolumeStartAddr = "resolumeStartAddr", resolumeStartValue = "resolumeStartValue"
    static let resolumeStopAddr = "resolumeStopAddr", resolumeStopValue = "resolumeStopValue"
    static let vmixEnabled = "vmixEnabled", vmixHost = "vmixHost", vmixPort = "vmixPort", vmixAutoAdd = "vmixAutoAdd"
    static let obsEnabled = "obsEnabled", obsHost = "obsHost", obsPort = "obsPort", obsPassword = "obsPassword"
    static let obsSceneStart = "obsSceneStart", obsSceneStop = "obsSceneStop"
    static let hotkeysEnabled = "hotkeysEnabled"
    static let channels = "channels.v1", audioChannel = "audioChannel", canvases = "canvases.v1"
}

final class AppController: ObservableObject {
    static weak var shared: AppController?

    let catalog = SourceCatalog()
    let mixer = AudioMixer()
    let obs = OBSClient()
    let canvasManager = CanvasManager()
    let virtualDisplays = VirtualDisplayManager()
    let diagnostics = Diagnostics()
    let network = NetworkMonitor()
    let updater = Updater()
    private let osc = OSCServer()
    private let oscOut = OSCSender()
    private let vmix = VMixClient()

    @Published var channels: [Channel] = []
    @Published var selectedID: UUID?
    @Published var runningCount = 0
    @Published var oscState = tr("Вимкнено", "Off")
    @Published var integrationLog = ""

    private var subs: [UUID: AnyCancellable] = [:]
    private var imageWork: [UUID: DispatchWorkItem] = [:]
    private var d: UserDefaults { .standard }

    var anyRunning: Bool { runningCount > 0 }
    var selected: Channel? { userChannels.first { $0.id == selectedID } ?? userChannels.first }

    /// Sources that belong to a virtual display live on the Virtual displays tab, not on Sources.
    func isVirtualChannel(_ ch: Channel) -> Bool {
        virtualDisplays.displays.contains { $0.config.name == ch.config.name }
    }
    var userChannels: [Channel] { channels.filter { !isVirtualChannel($0) } }
    func channel(named name: String) -> Channel? { channels.first { $0.config.name == name } }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            K.ndiName: "Mac Capture", K.fpsIndex: 6, K.customFPS: 30, K.resIndex: 3,
            K.showCursor: true, K.sourceID: "",
            K.ndiEnabled: true, K.syphonEnabled: true, K.syphonFlip: true, K.uyvy: false,
            K.cropL: 0.0, K.cropT: 0.0, K.cropR: 0.0, K.cropB: 0.0,
            K.audioEnabled: false, K.audioMode: AudioMode.all.rawValue,
            K.masterVolume: 1.0, K.masterMuted: false,
            K.oscInEnabled: false, K.oscInPort: 9000,
            K.resolumeEnabled: false, K.resolumeHost: "127.0.0.1", K.resolumePort: 7000,
            K.resolumeStartAddr: "/composition/columns/1/connect", K.resolumeStartValue: "1",
            K.resolumeStopAddr: "", K.resolumeStopValue: "1",
            K.vmixEnabled: false, K.vmixHost: "192.168.1.100", K.vmixPort: 8088, K.vmixAutoAdd: true,
            K.obsEnabled: false, K.obsHost: "127.0.0.1", K.obsPort: 4455, K.obsPassword: "",
            K.obsSceneStart: "", K.obsSceneStop: "",
            K.hotkeysEnabled: true,
        ])
    }

    init() {
        Self.registerDefaults()
        catalog.onContent = { [weak self] c in self?.mixer.refreshApps(from: c) }
        osc.onMessage = { [weak self] m in self?.handleOSC(m) }
        loadChannels()
        canvasManager.controller = self
        virtualDisplays.controller = self
        network.ndiLive = { [weak self] in
            self?.channels.contains { $0.engine.isRunning && $0.config.ndiEnabled } ?? false
        }
        Self.shared = self
        diagnostics.start(self)
        DispatchQueue.main.async { [weak self] in self?.virtualDisplays.restore() }
        DispatchQueue.main.async { [weak self] in
            self?.canvasManager.applyAll()       // reopen canvases that were visible last time
            self?.updater.checkInBackgroundIfDue()
            self?.applyOSCServer()
            self?.applyHotkeys()
            self?.applyOBS()
        }
    }

    // MARK: Channels: load / save / add / remove

    private func loadChannels() {
        var stored: [StoredChannel] = []
        if let data = d.data(forKey: K.channels),
           let list = try? JSONDecoder().decode([StoredChannel].self, from: data) {
            stored = list
        }
        if stored.isEmpty {
            // First run of the multi-source version: migrate the old single-source settings.
            var c = SourceConfig()
            c.name = d.string(forKey: K.ndiName) ?? "Mac Capture"
            c.sourceID = d.string(forKey: K.sourceID) ?? ""
            c.fpsIndex = d.integer(forKey: K.fpsIndex)
            c.customFPS = d.integer(forKey: K.customFPS)
            c.resIndex = d.integer(forKey: K.resIndex)
            c.showCursor = d.bool(forKey: K.showCursor)
            c.ndiEnabled = d.bool(forKey: K.ndiEnabled)
            c.syphonEnabled = d.bool(forKey: K.syphonEnabled)
            c.syphonFlip = d.bool(forKey: K.syphonFlip)
            c.uyvy = d.bool(forKey: K.uyvy)
            c.cropL = d.double(forKey: K.cropL); c.cropT = d.double(forKey: K.cropT)
            c.cropR = d.double(forKey: K.cropR); c.cropB = d.double(forKey: K.cropB)
            stored = [StoredChannel(id: UUID(), config: c)]
        }
        channels = stored.map { makeChannel(id: $0.id, config: $0.config) }
        selectedID = channels.first?.id
        saveChannels()
    }

    private func saveChannels() {
        let list = channels.map { StoredChannel(id: $0.id, config: $0.config) }
        if let data = try? JSONEncoder().encode(list) { d.set(data, forKey: K.channels) }
    }

    private func makeChannel(id: UUID, config: SourceConfig) -> Channel {
        let ch = Channel(id: id, config: config)
        ch.engine.mixer = mixer
        ch.onConfigChange = { [weak self] c, old in self?.configChanged(c, old: old) }
        ch.engine.onStarted = { [weak self, weak ch] in if let ch { self?.channelStarted(ch) } }
        ch.engine.onStopped = { [weak self, weak ch] in if let ch { self?.channelStopped(ch) } }
        subs[id] = ch.engine.$isRunning.sink { [weak self] _ in
            DispatchQueue.main.async { self?.recount() }
        }
        return ch
    }

    private func recount() {
        let n = channels.filter { $0.engine.isRunning }.count
        if n != runningCount { runningCount = n }
    }

    func uniqueName(_ base: String = "Mac Capture") -> String {
        let names = Set(channels.map { $0.config.name.lowercased() })
        if !names.contains(base.lowercased()) { return base }
        var i = 2
        while names.contains("\(base) \(i)".lowercased()) { i += 1 }
        return "\(base) \(i)"
    }

    func addChannel() {
        var c = selected?.config ?? SourceConfig()     // start from the current one's settings
        c.name = uniqueName()
        c.sourceID = catalog.items.first(where: { $0.group == .display })?.id ?? ""
        c.cropL = 0; c.cropT = 0; c.cropR = 0; c.cropB = 0
        let ch = makeChannel(id: UUID(), config: c)
        channels.append(ch)
        selectedID = ch.id
        saveChannels()
    }

    func removeChannel(_ ch: Channel, force: Bool = false) {
        guard force || userChannels.count > 1 else { return }
        if ch.engine.isRunning { ch.engine.stop() }
        subs[ch.id] = nil
        channels.removeAll { $0 === ch }
        canvasManager.channelRemoved(ch)
        if d.string(forKey: K.audioChannel) == ch.id.uuidString { d.removeObject(forKey: K.audioChannel) }
        if selectedID == ch.id { selectedID = userChannels.first?.id }
        saveChannels()
        recount()
    }

    /// Names shared by more than one channel (NDI/Syphon names must be unique).
    var duplicateNames: Set<String> {
        var seen: [String: Int] = [:]
        for c in channels { seen[c.config.name.lowercased(), default: 0] += 1 }
        return Set(seen.filter { $0.value > 1 }.map { $0.key })
    }

    // MARK: Start / stop

    func start(_ ch: Channel) {
        guard !ch.engine.isRunning else { return }
        if duplicateNames.contains(ch.config.name.lowercased()) {
            ch.engine.status = tr("Ім'я «\(ch.config.name)» вже зайняте іншим джерелом — дай унікальне ім'я", "Name “\(ch.config.name)” is used by another source — pick a unique name")
            return
        }
        guard let item = catalog.item(id: ch.config.sourceID)
                ?? catalog.items.first(where: { $0.group == .display }) else {
            ch.engine.status = tr("Обери, що захоплювати", "Choose what to capture")
            return
        }
        let c = ch.config
        let s = CaptureSettings(source: item, fps: c.fps, resolution: c.resolution, showCursor: c.showCursor,
                                ndiName: c.name, ndiEnabled: c.ndiEnabled, syphonEnabled: c.syphonEnabled,
                                syphonFlip: c.syphonFlip, uyvy: c.uyvy, audioEnabled: false, crop: c.crop)
        ch.engine.start(s, catalog: catalog)
        Log.write("[\(c.name)] start: \(item.title), \(c.fps.label) fps, NDI \(c.ndiEnabled ? "on" : "off"), Syphon \(c.syphonEnabled ? "on" : "off")")
    }

    func stop(_ ch: Channel) {
        ch.engine.stop()
        Log.write("[\(ch.config.name)] stop")
    }

    // MARK: Virtual displays → their own capture source (NDI + Syphon), named like the display

    func captureVirtualDisplay(name: String, displayID: CGDirectDisplayID, hz: Double, height: Int, attempt: Int = 0) {
        let sid = "d\(displayID)"
        catalog.refresh { [weak self] _ in
            guard let self else { return }
            guard self.catalog.item(id: sid) != nil else {
                // The new screen can take a moment to show up for capture.
                if attempt < 8 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        self.captureVirtualDisplay(name: name, displayID: displayID, hz: hz, height: height, attempt: attempt + 1)
                    }
                }
                return
            }
            let ch: Channel
            if let existing = self.channels.first(where: { $0.config.name == name }) {
                ch = existing                       // keep the user's own choices (NDI / Syphon on or off)
            } else {
                var c = SourceConfig()
                c.name = name
                c.showCursor = true
                c.ndiEnabled = true
                c.syphonEnabled = true
                ch = self.makeChannel(id: UUID(), config: c)
                self.channels.append(ch)
            }
            let resIndex = ResolutionOption.presets.firstIndex { $0.maxHeight == height } ?? 0
            let needsRestart = ch.engine.isRunning && ch.config.sourceID != sid
            if needsRestart { ch.engine.stop() }
            ch.config.sourceID = sid
            ch.config.resIndex = resIndex
            self.setFPS(hz, for: [ch])
            self.saveChannels()
            DispatchQueue.main.asyncAfter(deadline: .now() + (needsRestart ? 0.6 : 0)) { self.start(ch) }
        }
    }

    /// Outputs (NDI / Syphon) are fixed while live — apply a change by restarting.
    func restart(_ ch: Channel) {
        guard ch.engine.isRunning else { return }
        stop(ch)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.start(ch) }
    }

    func removeVirtualCapture(name: String) {
        if let ch = channel(named: name) { removeChannel(ch, force: true) }
    }

    func stopVirtualCapture(name: String) {
        if let ch = channels.first(where: { $0.config.name == name }), ch.engine.isRunning { stop(ch) }
    }

    func renameVirtualCapture(from: String, to: String) {
        guard from != to, let ch = channels.first(where: { $0.config.name == from }),
              !channels.contains(where: { $0.config.name == to }) else { return }
        let wasRunning = ch.engine.isRunning
        if wasRunning { ch.engine.stop() }
        ch.config.name = to
        if wasRunning { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.start(ch) } }
    }

    func toggle(_ ch: Channel) { ch.engine.isRunning ? stop(ch) : start(ch) }

    func startAll() {
        for ch in channels {
            if isVirtualChannel(ch) {
                // only if its display exists right now
                if let vd = virtualDisplays.displays.first(where: { $0.config.name == ch.config.name }), vd.displayID != 0 { start(ch) }
            } else {
                start(ch)
            }
        }
    }
    func stopAll() { channels.forEach { if $0.engine.isRunning { stop($0) } } }
    func toggleAll() { anyRunning ? stopAll() : startAll() }

    // MARK: Live changes

    private func configChanged(_ ch: Channel, old: SourceConfig) {
        saveChannels()
        guard ch.engine.isRunning else { return }
        if ch.config.fps != old.fps { ch.engine.updateFPS(ch.config.fps) }
        if !ch.config.imageEquals(old) {
            imageWork[ch.id]?.cancel()
            let w = DispatchWorkItem { [weak ch] in
                guard let ch else { return }
                ch.engine.updateImage(crop: ch.config.crop, resolution: ch.config.resolution,
                                      showCursor: ch.config.showCursor)
            }
            imageWork[ch.id] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
        }
    }

    func setFPS(_ v: Double, for list: [Channel]) {
        guard v >= 1 else { return }
        for ch in list {
            if let i = FPSOption.presets.firstIndex(where: { abs(Double($0.num) / Double($0.den) - v) < 0.01 }) {
                ch.config.fpsIndex = i
            } else {
                ch.config.fpsIndex = -1
                ch.config.customFPS = Int(min(240, v.rounded()))
            }
        }
    }

    // MARK: Audio — one shared mixer, sent with one chosen channel

    var audioChannel: Channel? {
        if let s = d.string(forKey: K.audioChannel), let ch = channels.first(where: { $0.id.uuidString == s }) { return ch }
        return channels.first
    }

    func setAudioChannel(_ ch: Channel) {
        d.set(ch.id.uuidString, forKey: K.audioChannel)
        objectWillChange.send()
        applyAudioEnabled()
    }

    func applyAudioEnabled() {
        let target = audioChannel
        for ch in channels where ch !== target { ch.engine.setAudioEnabled(false) }
        target?.engine.setAudioEnabled(d.bool(forKey: K.audioEnabled))
    }

    // MARK: Start/stop hooks

    private func channelStarted(_ ch: Channel) {
        recount()
        canvasManager.channelStarted(ch)
        if ch === audioChannel && d.bool(forKey: K.audioEnabled) { ch.engine.setAudioEnabled(true) }
        let first = !channels.contains { $0 !== ch && $0.engine.isRunning }
        if first {
            if d.bool(forKey: K.resolumeEnabled) {
                sendResolume(addrKey: K.resolumeStartAddr, valueKey: K.resolumeStartValue)
            }
            if d.bool(forKey: K.obsEnabled) {
                obs.setScene(d.string(forKey: K.obsSceneStart) ?? "")
            }
        }
        if d.bool(forKey: K.vmixEnabled) && d.bool(forKey: K.vmixAutoAdd) && ch.config.ndiEnabled {
            // Give NDI a moment to announce the source on the network.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak ch] in
                if let ch { self?.vmixAddInput(ch) }
            }
        }
    }

    private func channelStopped(_ ch: Channel) {
        recount()
        canvasManager.channelStopped(ch)
        guard !channels.contains(where: { $0.engine.isRunning }) else { return }
        if d.bool(forKey: K.resolumeEnabled) {
            sendResolume(addrKey: K.resolumeStopAddr, valueKey: K.resolumeStopValue)
        }
        if d.bool(forKey: K.obsEnabled) {
            obs.setScene(d.string(forKey: K.obsSceneStop) ?? "")
        }
    }

    // MARK: Resolume (OSC out)

    func sendResolume(addrKey: String, valueKey: String) {
        let addr = (d.string(forKey: addrKey) ?? "").trimmingCharacters(in: .whitespaces)
        guard addr.hasPrefix("/") else { return }
        let args = OSCArg.from(text: d.string(forKey: valueKey) ?? "").map { [$0] } ?? []
        oscOut.send(host: d.string(forKey: K.resolumeHost) ?? "127.0.0.1",
                    port: d.integer(forKey: K.resolumePort), OSCMessage(address: addr, args: args))
        integrationLog = "Resolume ← \(addr)"
    }

    // MARK: vMix

    /// Adds every running NDI channel to vMix (skips ones already there).
    func vmixAddAll() {
        let running = channels.filter { $0.engine.isRunning && $0.config.ndiEnabled }
        if running.isEmpty { integrationLog = tr("vMix: спершу запусти джерело з NDI", "vMix: start a source with NDI first") }
        running.forEach { vmixAddInput($0) }
    }

    func vmixAddInput(_ ch: Channel) {
        let name = ch.engine.ndiFullName
        guard !name.isEmpty else {
            integrationLog = tr("vMix: ім'я NDI-джерела «\(ch.config.name)» ще невідоме", "vMix: NDI name of “\(ch.config.name)” is not known yet")
            return
        }
        vmix.addNDIInputIfMissing(host: d.string(forKey: K.vmixHost) ?? "", port: d.integer(forKey: K.vmixPort),
                                  ndiName: name) { [weak self] msg in self?.integrationLog = msg }
    }

    func vmixFunction(_ f: String, title: String) {
        vmix.call(host: d.string(forKey: K.vmixHost) ?? "", port: d.integer(forKey: K.vmixPort), function: f) { [weak self] r in
            switch r {
            case .success: self?.integrationLog = "vMix: \(title) ✓"
            case .failure(let e): self?.integrationLog = "vMix: \(e.localizedDescription)"
            }
        }
    }

    // MARK: OBS

    func applyOBS() {
        if d.bool(forKey: K.obsEnabled) {
            obs.connect(host: d.string(forKey: K.obsHost) ?? "127.0.0.1", port: d.integer(forKey: K.obsPort),
                        password: d.string(forKey: K.obsPassword) ?? "")
        } else {
            obs.disconnect()
        }
    }

    // MARK: OSC in

    func applyOSCServer() {
        guard d.bool(forKey: K.oscInEnabled) else {
            osc.stop()
            oscState = tr("Вимкнено", "Off")
            return
        }
        let port = d.integer(forKey: K.oscInPort)
        do {
            try osc.start(port: UInt16(clamping: port))
            oscState = tr("Слухаю UDP-порт \(port)", "Listening on UDP port \(port)")
        } catch {
            oscState = tr("Не вдалося відкрити порт \(port): \(error.localizedDescription)", "Could not open port \(port): \(error.localizedDescription)")
        }
    }

    /// OSC commands. Without a number they act on all sources; with one, on that source (1-based):
    ///   /ndicapture/start · /ndicapture/2/start · /ndicapture/fps 60 · /ndicapture/2/fps 30
    private func handleOSC(_ m: OSCMessage) {
        var parts = m.address.lowercased().split(separator: "/").map(String.init)
        guard parts.first == "ndicapture" else { return }
        parts.removeFirst()
        if parts.first == "canvas" {
            handleCanvasOSC(Array(parts.dropFirst()), m)
            return
        }
        var target: Channel?
        if let n = parts.first.flatMap({ Int($0) }) {
            guard n >= 1, n <= channels.count else { return }
            target = channels[n - 1]
            parts.removeFirst()
        }
        let cmd = parts.joined(separator: "/")
        let num = m.args.first?.number
        let list = target.map { [$0] } ?? channels

        switch cmd {
        case "start": if pressed(m) { list.forEach { start($0) } }
        case "stop": if pressed(m) { list.forEach { if $0.engine.isRunning { stop($0) } } }
        case "toggle":
            if pressed(m) { if let t = target { toggle(t) } else { toggleAll() } }
        case "fps": if let v = num { setFPS(v, for: list) }
        case _ where cmd.hasPrefix("fps/"):
            // Resolume can only send numbers as the value, so the FPS can be part of the address: /ndicapture/fps/60
            if pressed(m), let v = Double(cmd.dropFirst(4)) { setFPS(v, for: list) }
        case "source":
            // /ndicapture/2/source "Экран 2" — only while that source is stopped
            guard let ch = target ?? channels.first, !ch.engine.isRunning,
                  let q = m.args.first?.string?.lowercased(),
                  let item = catalog.items.first(where: { $0.title.lowercased().contains(q) }) else { return }
            ch.config.sourceID = item.id
        case "volume":
            if let v = num { mixer.masterVolume = max(0, min(1, v > 1 ? v / 100 : v)) }
        case "mute":
            mixer.masterMuted = (num ?? 1) > 0.5
        case "app/volume":
            // args: "AppName", level (0..1 or 0..100)
            if let name = m.args.first?.string, let v = m.args.dropFirst().first?.number {
                mixer.setVolume(appNamed: name, v > 1 ? v / 100 : v)
            }
        default:
            return
        }
        integrationLog = "OSC → \(m.address) \(argsText(m))"
    }

    /// Addresses that behave like Resolume clip/column state (0 empty, 1 not playing, 2 preview, 3 playing).
    private var stateAddresses = Set<String>()

    /// "Pressed" for buttons (1/0) and Resolume clips: only the playing state (≥2) counts,
    /// the 1 that Resolume sends when the clip stops is ignored.
    private func pressed(_ m: OSCMessage) -> Bool {
        guard let first = m.args.first else { return true }
        let key = m.address.lowercased()
        if case .int(let i) = first {
            if i >= 2 { stateAddresses.insert(key); return true }
            if i == 1 && stateAddresses.contains(key) { return false }
        }
        return m.isPress
    }

    private func argsText(_ m: OSCMessage) -> String {
        m.args.map { a -> String in
            switch a {
            case .int(let i): return "\(i)"
            case .float(let f): return String(format: "%.2f", f)
            case .string(let s): return "\"\(s)\""
            case .bool(let b): return b ? "true" : "false"
            }
        }.joined(separator: " ")
    }

    /// /ndicapture/canvas/1/source "Mac Capture 2" · /ndicapture/canvas/1/show 1|0 · /ndicapture/canvas/hide
    private func handleCanvasOSC(_ parts: [String], _ m: OSCMessage) {
        if parts == ["hide"] {
            if pressed(m) { canvasManager.hideAll() }
            integrationLog = "OSC → \(m.address) \(argsText(m))"
            return
        }
        guard parts.count >= 2, let n = Int(parts[0]), n >= 1, n <= canvasManager.canvases.count else { return }
        let c = canvasManager.canvases[n - 1]
        // Number in the address (for Resolume): /ndicapture/canvas/1/source/2 → my source #2, /source/0 → black
        if parts.count == 3, parts[1] == "source", let k = Int(parts[2]) {
            guard pressed(m) else { return }
            if k == 0 {
                c.config.sourceType = "none"
            } else if k >= 1, k <= channels.count {
                c.config.channelID = channels[k - 1].id
                c.config.sourceType = "channel"
            }
            integrationLog = "OSC → \(m.address) \(argsText(m))"
            return
        }
        guard parts.count == 2 else { return }
        switch parts[1] {
        case "source":
            if let name = m.args.first?.string { canvasManager.setSource(c, named: name) }
        case "show":
            c.config.visible = (m.args.first?.number ?? 1) > 0.5
        default:
            return
        }
        integrationLog = "OSC → \(m.address) \(argsText(m))"
    }

    // MARK: Hotkeys

    func applyHotkeys() {
        HotKeyCenter.shared.unregisterAll()
        // Safety: ⌃⌥⌘C always hides every canvas, even with hotkeys turned off.
        HotKeyCenter.shared.register(id: 3, keyCode: kVK_ANSI_C, modifiers: cmdKey | optionKey | controlKey) { [weak self] in
            self?.canvasManager.hideAll()
        }
        guard d.bool(forKey: K.hotkeysEnabled) else { return }
        let mods = cmdKey | optionKey | controlKey
        HotKeyCenter.shared.register(id: 1, keyCode: kVK_ANSI_S, modifiers: mods) { [weak self] in self?.toggleAll() }
        HotKeyCenter.shared.register(id: 2, keyCode: kVK_ANSI_M, modifiers: mods) { [weak self] in self?.mixer.masterMuted.toggle() }
    }
}
