import AppKit
import CoreVideo
import Foundation
import QuartzCore

// MARK: - NDI runtime (shared)

enum NDIRuntime {
    private static var loaded = false
    static func ensureLoaded() -> Bool {
        if loaded { return true }
        var buf = [CChar](repeating: 0, count: 2048)
        let bundled = Bundle.main.privateFrameworksPath.map { $0 + "/libndi.dylib" }
        loaded = ndi_load(bundled, &buf, Int32(buf.count)) != 0
        return loaded
    }
}

// MARK: - Model

enum CanvasFit: String, Codable, CaseIterable, Identifiable {
    case fit, fill, stretch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fit: return tr("Вписати", "Fit")
        case .fill: return tr("Заповнити", "Fill")
        case .stretch: return tr("Розтягнути", "Stretch")
        }
    }
    var gravity: CALayerContentsGravity {
        switch self {
        case .fit: return .resizeAspect
        case .fill: return .resizeAspectFill
        case .stretch: return .resize
        }
    }
}

struct CanvasConfig: Codable, Equatable {
    var name = "Canvas 1"
    var displayUUID = ""
    var sourceType = "none"          // "none" | "channel" | "ndi"
    var channelID: UUID?
    var ndiName = ""
    var fit: CanvasFit = .fit
    var visible = false

    /// Everything except the name — a change here means the output must be re-applied.
    func outputEquals(_ o: CanvasConfig) -> Bool {
        displayUUID == o.displayUUID && sourceType == o.sourceType && channelID == o.channelID &&
            ndiName == o.ndiName && fit == o.fit && visible == o.visible
    }
}

struct StoredCanvas: Codable {
    var id: UUID
    var config: CanvasConfig
}

struct ScreenInfo: Identifiable, Hashable {
    let id: String          // display UUID (stable across reboots)
    let name: String
    let isMain: Bool
    let size: String
}

// MARK: - Fullscreen output window

final class CanvasLayerView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.actions = ["contents": NSNull()]   // no fade between frames
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ pb: CVPixelBuffer?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = pb.flatMap { CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }
        CATransaction.commit()
    }

    func setFit(_ fit: CanvasFit) { layer?.contentsGravity = fit.gravity }
}

final class CanvasWindow: NSWindow {
    let view: CanvasLayerView

    init(screen: NSScreen, onMainScreen: Bool) {
        view = CanvasLayerView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .black
        hasShadow = false
        ignoresMouseEvents = true                 // click-through, never steals focus
        sharingType = .none                       // never captured by our own screen capture (no mirror loop)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // External monitors: cover the menu bar too. Main monitor: stay below menus so the Mac stays usable.
        level = onMainScreen ? .normal : .screenSaver
        contentView = view
        place(on: screen, onMainScreen: onMainScreen)
    }

    func place(on screen: NSScreen, onMainScreen: Bool) {
        level = onMainScreen ? .normal : .screenSaver
        setFrame(screen.frame, display: true)
        view.frame = NSRect(origin: .zero, size: screen.frame.size)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - NDI receiver

final class NDIReceiver {
    private let recv: UnsafeMutableRawPointer
    private let queue = DispatchQueue(label: "ndicapture.recv", qos: .userInteractive)
    private let lock = NSLock()
    private var active = true
    private var pool: CVPixelBufferPool?
    private var poolW = 0, poolH = 0
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onState: ((String) -> Void)?

    init?(source: String) {
        guard NDIRuntime.ensureLoaded(), let r = ndi_recv_create(source) else { return nil }
        recv = r
    }

    func start() {
        queue.async { [weak self] in self?.loop() }
    }

    func stop() {
        lock.lock(); active = false; lock.unlock()
        queue.sync {}
        ndi_recv_destroy(recv)
    }

    private var isActive: Bool { lock.lock(); defer { lock.unlock() }; return active }

    private func loop() {
        var lastFrame = Date()
        var reportedWaiting = false
        while isActive {
            var w: Int32 = 0, h: Int32 = 0, stride: Int32 = 0
            var data: UnsafePointer<UInt8>?
            var handle: UnsafeMutableRawPointer?
            let r = ndi_recv_video(recv, 100, &w, &h, &stride, &data, &handle)
            if r == 1, let data, w > 0, h > 0 {
                if let pb = makeBuffer(Int(w), Int(h)) {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let dst = CVPixelBufferGetBaseAddress(pb) {
                        let dstStride = CVPixelBufferGetBytesPerRow(pb)
                        let rowBytes = min(Int(stride), dstStride, Int(w) * 4)
                        for y in 0..<Int(h) {
                            memcpy(dst + y * dstStride, data + y * Int(stride), rowBytes)
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    onFrame?(pb)
                }
                ndi_recv_free(recv, handle)
                lastFrame = Date()
                reportedWaiting = false
            } else if !reportedWaiting && Date().timeIntervalSince(lastFrame) > 2 {
                reportedWaiting = true
                onState?(tr("Немає сигналу від NDI-джерела", "No signal from NDI source"))
            }
        }
    }

    private func makeBuffer(_ w: Int, _ h: Int) -> CVPixelBuffer? {
        if pool == nil || poolW != w || poolH != h {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p
            poolW = w
            poolH = h
        }
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        return pb
    }
}

// MARK: - One canvas

final class CanvasOutput: ObservableObject, Identifiable {
    let id: UUID
    @Published var config: CanvasConfig { didSet { onConfigChange?(self, oldValue) } }
    @Published var status = ""
    @Published var fps: Double = 0
    @Published var frameSize = ""
    var onConfigChange: ((CanvasOutput, CanvasConfig) -> Void)?

    fileprivate var window: CanvasWindow?
    fileprivate var receiver: NDIReceiver?

    private let lock = NSLock()
    private var pending: CVPixelBuffer?
    private var scheduled = false
    private var shown: CVPixelBuffer?       // keep the displayed frame alive
    private var frames = 0

    init(id: UUID = UUID(), config: CanvasConfig) {
        self.id = id
        self.config = config
    }

    /// Called from capture/receive threads; shows at most one frame per main-loop turn.
    func present(_ pb: CVPixelBuffer) {
        lock.lock()
        pending = pb
        frames += 1
        let needSchedule = !scheduled
        scheduled = true
        lock.unlock()
        guard needSchedule else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pb = self.pending
            self.pending = nil
            self.scheduled = false
            self.lock.unlock()
            guard let pb else { return }
            self.shown = pb
            self.window?.view.show(pb)
        }
    }

    func clear() {
        lock.lock(); pending = nil; lock.unlock()
        shown = nil
        window?.view.show(nil)
    }

    fileprivate func takeFrameCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = frames; frames = 0; return n
    }

    var currentSize: String {
        guard let pb = shown else { return "" }
        return "\(CVPixelBufferGetWidth(pb))×\(CVPixelBufferGetHeight(pb))"
    }
}

// MARK: - Manager

final class CanvasManager: ObservableObject {
    @Published var canvases: [CanvasOutput] = []
    @Published var selectedID: UUID?
    @Published var screens: [ScreenInfo] = []
    @Published var ndiSources: [String] = []

    weak var controller: AppController?
    private var finder: UnsafeMutableRawPointer?
    private var discoveryTimer: Timer?
    private var statsTimer: Timer?
    private var screenObserver: NSObjectProtocol?

    var selected: CanvasOutput? { canvases.first { $0.id == selectedID } ?? canvases.first }
    var anyVisible: Bool { canvases.contains { $0.config.visible } }

    init() {
        refreshScreens()
        load()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshScreens()
            self?.canvases.forEach { self?.apply($0) }
        }
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.canvases.forEach { c in
                let f = Double(c.takeFrameCount())
                if c.fps != f { c.fps = f }
                let s = c.currentSize
                if c.frameSize != s { c.frameSize = s }
            }
        }
    }

    // MARK: Screens

    static func uuid(of screen: NSScreen) -> String? {
        guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let u = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(n.uint32Value))?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }

    func refreshScreens() {
        let main = NSScreen.screens.first
        screens = NSScreen.screens.compactMap { s in
            guard let id = Self.uuid(of: s) else { return nil }
            let px = s.frame.size
            return ScreenInfo(id: id, name: s.localizedName, isMain: s == main,
                              size: "\(Int(px.width * s.backingScaleFactor))×\(Int(px.height * s.backingScaleFactor))")
        }
    }

    private func screen(for uuid: String) -> NSScreen? {
        NSScreen.screens.first { Self.uuid(of: $0) == uuid }
    }

    // MARK: Persistence

    private func load() {
        var stored: [StoredCanvas] = []
        if let data = UserDefaults.standard.data(forKey: K.canvases),
           let list = try? JSONDecoder().decode([StoredCanvas].self, from: data) {
            stored = list
        }
        canvases = stored.map { make(id: $0.id, config: $0.config) }
        selectedID = canvases.first?.id
    }

    private func save() {
        let list = canvases.map { StoredCanvas(id: $0.id, config: $0.config) }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: K.canvases) }
    }

    private func make(id: UUID, config: CanvasConfig) -> CanvasOutput {
        let c = CanvasOutput(id: id, config: config)
        c.onConfigChange = { [weak self] c, old in
            self?.save()
            if !c.config.outputEquals(old) { self?.apply(c) }
        }
        return c
    }

    // MARK: Add / remove

    func add() {
        var cfg = CanvasConfig()
        cfg.name = "Canvas \(canvases.count + 1)"
        // Prefer an external monitor that has no canvas yet.
        let used = Set(canvases.map { $0.config.displayUUID })
        cfg.displayUUID = (screens.first { !$0.isMain && !used.contains($0.id) }
                           ?? screens.first { !$0.isMain } ?? screens.first)?.id ?? ""
        let c = make(id: UUID(), config: cfg)
        canvases.append(c)
        selectedID = c.id
        save()
    }

    func remove(_ c: CanvasOutput) {
        detach(c)
        c.window?.orderOut(nil)
        c.window = nil
        canvases.removeAll { $0 === c }
        if selectedID == c.id { selectedID = canvases.first?.id }
        save()
    }

    func hideAll() {
        canvases.forEach { if $0.config.visible { $0.config.visible = false } }
    }

    func applyAll() { canvases.forEach { apply($0) } }

    // MARK: Output

    private func detach(_ c: CanvasOutput) {
        controller?.channels.forEach { $0.engine.removeTap(c.id) }
        if let r = c.receiver {
            c.receiver = nil
            DispatchQueue.global(qos: .userInitiated).async { r.stop() }
        }
        c.clear()
    }

    func apply(_ c: CanvasOutput) {
        detach(c)
        guard c.config.visible else {
            c.window?.orderOut(nil)
            c.status = tr("Приховано", "Hidden")
            return
        }
        guard let screen = screen(for: c.config.displayUUID) else {
            c.window?.orderOut(nil)
            c.status = tr("Монітор не підключено", "Display not connected")
            return
        }
        let onMain = screen == NSScreen.screens.first
        if let w = c.window {
            w.place(on: screen, onMainScreen: onMain)
        } else {
            c.window = CanvasWindow(screen: screen, onMainScreen: onMain)
        }
        c.window?.view.setFit(c.config.fit)
        c.window?.orderFrontRegardless()

        switch c.config.sourceType {
        case "channel":
            guard let ch = controller?.channels.first(where: { $0.id == c.config.channelID }) else {
                c.status = tr("Джерело видалено — обери інше", "Source was removed — choose another")
                return
            }
            ch.engine.addTap(c.id) { [weak c] pb in c?.present(pb) }
            c.status = ch.engine.isRunning
                ? tr("Показує «\(ch.config.name)»", "Showing “\(ch.config.name)”")
                : tr("Чекає на запуск «\(ch.config.name)»", "Waiting for “\(ch.config.name)” to start")
        case "ndi":
            guard !c.config.ndiName.isEmpty else { c.status = tr("Обери NDI-джерело", "Choose an NDI source"); return }
            guard let r = NDIReceiver(source: c.config.ndiName) else {
                c.status = tr("NDI недоступний (немає NDI runtime)", "NDI unavailable (no NDI runtime)")
                return
            }
            r.onFrame = { [weak c] pb in c?.present(pb) }
            r.onState = { [weak c] msg in DispatchQueue.main.async { c?.status = msg } }
            c.receiver = r
            r.start()
            c.status = tr("Приймає NDI «\(c.config.ndiName)»", "Receiving NDI “\(c.config.ndiName)”")
        default:
            c.status = tr("Чорний екран — джерело не обрано", "Black — no source chosen")
        }
    }

    // MARK: Channel events

    func channelStarted(_ ch: Channel) {
        for c in canvases where c.config.sourceType == "channel" && c.config.channelID == ch.id && c.config.visible {
            c.status = tr("Показує «\(ch.config.name)»", "Showing “\(ch.config.name)”")
        }
    }

    func channelStopped(_ ch: Channel) {
        for c in canvases where c.config.sourceType == "channel" && c.config.channelID == ch.id && c.config.visible {
            c.clear()
            c.status = tr("Чекає на запуск «\(ch.config.name)»", "Waiting for “\(ch.config.name)” to start")
        }
    }

    func channelRemoved(_ ch: Channel) {
        for c in canvases where c.config.sourceType == "channel" && c.config.channelID == ch.id {
            apply(c)
        }
    }

    // MARK: Source switching (UI / OSC)

    /// Matches one of our sources by name first, then an NDI source on the network.
    func setSource(_ c: CanvasOutput, named q: String) {
        let s = q.lowercased()
        if s == "none" || s.isEmpty { c.config.sourceType = "none"; return }
        if let ch = controller?.channels.first(where: { $0.config.name.lowercased() == s }) {
            c.config.channelID = ch.id
            c.config.sourceType = "channel"
        } else if let n = ndiSources.first(where: { $0.lowercased().contains(s) }) {
            c.config.ndiName = n
            c.config.sourceType = "ndi"
        }
    }

    // MARK: NDI discovery (only while the Canvas tab is open)

    func startDiscovery() {
        guard discoveryTimer == nil, NDIRuntime.ensureLoaded() else { return }
        if finder == nil { finder = ndi_find_create() }
        pollSources()
        discoveryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.pollSources() }
    }

    func stopDiscovery() {
        discoveryTimer?.invalidate()
        discoveryTimer = nil
    }

    private func pollSources() {
        guard let finder else { return }
        var buf = [CChar](repeating: 0, count: 16384)
        _ = ndi_find_sources(finder, &buf, Int32(buf.count))
        let list = String(cString: buf).split(separator: "\n").map(String.init).sorted()
        if list != ndiSources { ndiSources = list }
    }
}
