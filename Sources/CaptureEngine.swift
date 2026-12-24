import Accelerate
import AppKit
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

// MARK: - Model

struct FPSOption: Hashable {
    let label: String
    let num: Int32
    let den: Int32

    static let presets: [FPSOption] = [
        .init(label: "10", num: 10, den: 1),
        .init(label: "15", num: 15, den: 1),
        .init(label: "23.976", num: 24000, den: 1001),
        .init(label: "24", num: 24, den: 1),
        .init(label: "25", num: 25, den: 1),
        .init(label: "29.97", num: 30000, den: 1001),
        .init(label: "30", num: 30, den: 1),
        .init(label: "50", num: 50, den: 1),
        .init(label: "59.94", num: 60000, den: 1001),
        .init(label: "60", num: 60, den: 1),
        .init(label: "120", num: 120, den: 1),
    ]
}

struct ResolutionOption: Hashable {
    let label: String
    let maxHeight: Int   // 0 = native pixels
    static var presets: [ResolutionOption] { [
        .init(label: tr("Рідна (Retina, важко для мережі)", "Native (Retina, heavy on network)"), maxHeight: 0),
        .init(label: "2160p (4K)", maxHeight: 2160),
        .init(label: "1440p", maxHeight: 1440),
        .init(label: "1080p", maxHeight: 1080),
        .init(label: "720p", maxHeight: 720),
    ] }
}

enum SourceGroup { case display, app, window }

enum SourceKind: Hashable {
    case display(CGDirectDisplayID)
    case app(pid_t)
    case window(CGWindowID)
}

struct SourceItem: Identifiable, Hashable {
    let id: String
    let kind: SourceKind
    let group: SourceGroup
    let title: String
}

struct CaptureSettings {
    var source: SourceItem
    var fps: FPSOption
    var resolution: ResolutionOption
    var showCursor: Bool
    var ndiName: String
    var ndiEnabled: Bool
    var syphonEnabled: Bool
    var syphonFlip: Bool
    var uyvy: Bool
    var audioEnabled: Bool
    /// Crop in percent of the source: left, top, right, bottom.
    var crop: (l: Double, t: Double, r: Double, b: Double)
}

// MARK: - Engine

final class CaptureEngine: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published var isRunning = false
    @Published var isBusy = false
    @Published var status = tr("Готово", "Ready")
    @Published var captureFPS: Double = 0
    @Published var sendFPS: Double = 0
    @Published var connections = 0
    @Published var outputSize = "—"
    @Published var ndiInfo = ""
    @Published var ndiFullName = ""
    @Published var onProgram = false
    @Published var onPreview = false
    @Published var syphonClients = false
    let syphonAvailable = syphon_available() != 0

    weak var mixer: AudioMixer?
    /// True while this channel feeds the shared audio mixer into its NDI sender.
    private(set) var ownsAudio = false
    var onStarted: (() -> Void)?
    var onStopped: (() -> Void)?

    private(set) var content: SCShareableContent?
    private var audioDisplay: SCDisplay?
    /// Source size in points and point→pixel scale, kept so crop/resolution can change live.
    private var sourceSize: CGSize = .zero
    private var pointScale: CGFloat = 2
    private var stream: SCStream?
    private var config: SCStreamConfiguration?
    private var statsTimer: Timer?
    private var activity: NSObjectProtocol?
    private var ndiLoaded = false

    private let videoQueue = DispatchQueue(label: "ndicapture.video", qos: .userInteractive)
    private let sendQueue = DispatchQueue(label: "ndicapture.send", qos: .userInteractive)

    // Shared between threads — access under `lock`.
    private let lock = NSLock()
    private var sender: UnsafeMutableRawPointer?
    private var syphon: UnsafeMutableRawPointer?
    private var syphonFlip = true
    private var latest: CVPixelBuffer?
    private var active = false
    private var useUYVY = false
    private var fpsN: Int32 = 30
    private var fpsD: Int32 = 1
    private var capturedCount = 0
    private var sentCount = 0
    // Own cursor for display capture (see CursorOverlay.swift)
    private var ownCursor = false              // draw the pointer ourselves right now
    private var cursorDisplay: CGDirectDisplayID = 0
    private var cursorSourceRect = CGRect.zero
    private var rawLatest: CVPixelBuffer?
    private var rawDirty = false
    private var composer: DispatchSourceTimer?
    private let composeQueue = DispatchQueue(label: "ndicapture.cursor", qos: .userInteractive)
    private let compositor = CursorCompositor()
    private var lastCursorSeq: UInt64 = .max
    private var trackingCursor = false
    /// Local frame consumers (Canvas outputs) — get each new frame directly, no NDI round trip.
    private var taps: [UUID: (CVPixelBuffer) -> Void] = [:]

    func addTap(_ id: UUID, _ f: @escaping (CVPixelBuffer) -> Void) {
        lock.lock(); taps[id] = f; lock.unlock()
    }

    func removeTap(_ id: UUID) {
        lock.lock(); taps[id] = nil; lock.unlock()
    }

    private let myPID = ProcessInfo.processInfo.processIdentifier

    // MARK: Permissions & sources

    func ensurePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        status = tr("Дай доступ: Системні параметри → Конфіденційність і безпека → Запис екрана, потім перезапусти програму.", "Grant access: System Settings → Privacy & Security → Screen Recording, then restart the app.")
        return false
    }

    // MARK: Start / stop

    func start(_ s: CaptureSettings, catalog: SourceCatalog) {
        guard !isRunning, !isBusy else { return }
        guard ensurePermission() else { return }
        guard s.ndiEnabled || s.syphonEnabled else { status = tr("Увімкни хоча б один вихід: NDI або Syphon", "Turn on at least one output: NDI or Syphon"); return }

        if s.ndiEnabled && !ndiLoaded {
            var buf = [CChar](repeating: 0, count: 2048)
            let bundled = Bundle.main.privateFrameworksPath.map { $0 + "/libndi.dylib" }
            if ndi_load(bundled, &buf, Int32(buf.count)) == 0 {
                status = tr("Не знайдено NDI runtime. Встанови NDI SDK for Apple (див. README) або вимкни NDI і використовуй лише Syphon.", "NDI runtime not found. Install NDI SDK for Apple (see README) or turn NDI off and use Syphon only.")
                return
            }
            ndiLoaded = true
            ndiInfo = "NDI \(String(cString: ndi_version())) · \(String(cString: buf))"
        }

        isBusy = true
        status = tr("Запуск…", "Starting…")
        catalog.refresh { [weak self] c in
            guard let self else { return }
            guard let c else { self.fail(tr("Немає доступу до запису екрана", "No screen recording access")); return }
            self.content = c
            self.startWithContent(s)
        }
    }

    private func startWithContent(_ s: CaptureSettings) {
        guard let content else { fail(tr("Немає списку джерел", "No source list")); return }

        let filter: SCContentFilter
        var audioDisplay: SCDisplay? = content.displays.first
        switch s.source.kind {
        case .display(let id):
            guard let d = content.displays.first(where: { $0.displayID == id }) else { fail(tr("Екран не знайдено", "Display not found")); return }
            let own = content.windows.filter { $0.owningApplication?.processID == myPID }
            filter = SCContentFilter(display: d, excludingWindows: own)
            audioDisplay = d
        case .window(let id):
            guard let w = content.windows.first(where: { $0.windowID == id }) else { fail(tr("Вікно закрите — онови список", "Window closed — refresh the list")); return }
            filter = SCContentFilter(desktopIndependentWindow: w)
            audioDisplay = content.displays.first { $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) } ?? audioDisplay
        case .app(let pid):
            guard let a = content.applications.first(where: { $0.processID == pid }) else { fail(tr("Застосунок не знайдено", "App not found")); return }
            let appWindows = content.windows.filter { $0.owningApplication?.processID == pid }
            let biggest = appWindows.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            let display = content.displays.first { d in
                guard let b = biggest else { return false }
                return d.frame.contains(CGPoint(x: b.frame.midX, y: b.frame.midY))
            } ?? content.displays.first
            guard let display else { fail(tr("Немає екрана", "No display")); return }
            filter = SCContentFilter(display: display, including: [a], exceptingWindows: [])
            audioDisplay = display
        }

        let full = filter.contentRect.size
        let scale = CGFloat(filter.pointPixelScale)
        let geo = Self.geometry(full: full, scale: scale, crop: s.crop, maxHeight: s.resolution.maxHeight)
        let w = geo.width, h = geo.height

        let cfg = SCStreamConfiguration()
        cfg.width = w
        cfg.height = h
        cfg.sourceRect = geo.rect
        cfg.minimumFrameInterval = CMTime(value: CMTimeValue(s.fps.den), timescale: CMTimeScale(s.fps.num))
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.colorSpaceName = CGColorSpace.sRGB
        cfg.queueDepth = 6
        var displayID: CGDirectDisplayID = 0
        if case .display(let id) = s.source.kind { displayID = id }
        cfg.showsCursor = displayID == 0 ? s.showCursor : false   // displays: we draw the pointer ourselves
        cfg.scalesToFit = true
        cfg.preservesAspectRatio = true
        cfg.captureResolution = .best          // Retina-quality source before scaling (sharper text)

        let name = s.ndiName.trimmingCharacters(in: .whitespaces).isEmpty ? "Mac Capture" : s.ndiName

        var inst: UnsafeMutableRawPointer?
        if s.ndiEnabled {
            inst = ndi_send_create(name, 1)
            if inst == nil { fail(tr("Не вдалося створити NDI-відправник", "Could not create NDI sender")); return }
        }
        var syph: UnsafeMutableRawPointer?
        if s.syphonEnabled && syphonAvailable {
            syph = syphon_create(name)
        }

        let st = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try st.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        } catch {
            if let inst { ndi_send_destroy(inst) }
            if let syph { syphon_destroy(syph) }
            fail(tr("Помилка налаштування: \(error.localizedDescription)", "Setup error: \(error.localizedDescription)"))
            return
        }

        lock.lock()
        sender = inst
        syphon = syph
        syphonFlip = s.syphonFlip
        useUYVY = s.uyvy
        latest = nil
        fpsN = s.fps.num
        fpsD = s.fps.den
        capturedCount = 0
        sentCount = 0
        active = true
        cursorDisplay = displayID
        cursorSourceRect = geo.rect
        ownCursor = displayID != 0 && s.showCursor
        rawLatest = nil
        rawDirty = false
        lastCursorSeq = .max
        lock.unlock()

        st.startCapture { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.teardown()
                    self.fail(tr("Не вдалося почати захоплення: \(error.localizedDescription)", "Could not start capture: \(error.localizedDescription)"))
                    return
                }
                self.stream = st
                self.config = cfg
                self.sourceSize = full
                self.pointScale = scale
                self.isRunning = true
                self.isBusy = false
                self.outputSize = "\(w)×\(h)"
                var outs: [String] = []
                if inst != nil { outs.append("NDI") }
                if syph != nil { outs.append("Syphon") }
                self.status = tr("В ефірі (\(outs.joined(separator: " + "))): «\(name)»", "Live (\(outs.joined(separator: " + "))): “\(name)”")
                if s.syphonEnabled && syph == nil {
                    self.status += tr(" · Syphon недоступний у цій збірці", " · Syphon is not available in this build")
                }
                self.ndiFullName = inst.map { String(cString: ndi_send_source_name($0)) } ?? ""
                self.activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .latencyCritical], reason: "NDI capture")
                self.audioDisplay = audioDisplay
                if inst != nil {
                    self.sendQueue.async { [weak self] in self?.sendLoop() }
                    if s.audioEnabled { self.setAudioEnabled(true) }
                }
                if displayID != 0 { self.startComposer(fps: s.fps) }
                self.startStats()
                self.onStarted?()
            }
        }
    }

    func stop() {
        guard isRunning, !isBusy else { return }
        isBusy = true
        status = tr("Зупинка…", "Stopping…")
        if ownsAudio { mixer?.stop(); ownsAudio = false }
        let st = stream
        stream = nil
        config = nil
        statsTimer?.invalidate()
        statsTimer = nil
        if let st {
            st.stopCapture { [weak self] _ in self?.teardown() }
        } else {
            teardown()
        }
    }

    /// Turns NDI audio on/off while running (no-op when stopped or NDI is off).
    func setAudioEnabled(_ on: Bool) {
        guard isRunning, let mixer else { return }
        if !on {
            if ownsAudio { mixer.stop(); ownsAudio = false }
            return
        }
        guard !ownsAudio, currentSender() != nil, let c = content, let d = audioDisplay else { return }
        mixer.start(content: c, display: d) { [weak self] in self?.currentSender() }   // restarts if another channel had it
        ownsAudio = true
    }

    private func currentSender() -> UnsafeMutableRawPointer? {
        lock.lock(); defer { lock.unlock() }
        return active ? sender : nil
    }

    /// Frees NDI/Syphon after capture callbacks have drained.
    private func teardown() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.videoQueue.sync {}
            self.stopComposer()
            self.lock.lock(); self.active = false; self.lock.unlock()
            self.sendQueue.sync {}
            self.lock.lock()
            let inst = self.sender, syph = self.syphon
            self.sender = nil
            self.syphon = nil
            self.latest = nil
            self.lock.unlock()
            if let inst { ndi_send_destroy(inst) }
            DispatchQueue.main.async {
                if let syph { syphon_destroy(syph) }   // GL/Syphon cleanup on main
                if let a = self.activity { ProcessInfo.processInfo.endActivity(a) }
                self.activity = nil
                let wasRunning = self.isRunning
                self.isRunning = false
                self.isBusy = false
                self.captureFPS = 0
                self.sendFPS = 0
                self.connections = 0
                self.onProgram = false
                self.onPreview = false
                self.syphonClients = false
                if self.status == tr("Зупинка…", "Stopping…") { self.status = tr("Зупинено", "Stopped") }
                if wasRunning { self.onStopped?() }
            }
        }
    }

    private func fail(_ message: String) {
        isBusy = false
        status = message
    }

    /// Crop rectangle (source points) and output size (pixels, even) for the given settings.
    static func geometry(full: CGSize, scale: CGFloat, crop: (l: Double, t: Double, r: Double, b: Double),
                         maxHeight: Int) -> (rect: CGRect, width: Int, height: Int) {
        func pct(_ v: Double) -> CGFloat { CGFloat(max(0, min(45, v)) / 100) }
        let cl = pct(crop.l), ct = pct(crop.t), cr = pct(crop.r), cb = pct(crop.b)
        let rect = CGRect(x: full.width * cl, y: full.height * ct,
                          width: full.width * (1 - cl - cr), height: full.height * (1 - ct - cb))
        var w = Int((rect.width * scale).rounded())
        var h = Int((rect.height * scale).rounded())
        if maxHeight > 0 && h > maxHeight {
            w = Int((Double(w) * Double(maxHeight) / Double(h)).rounded())
            h = maxHeight
        }
        return (rect, max(2, w & ~1), max(2, h & ~1))
    }

    /// Changes crop, output resolution and cursor live, without restarting the stream.
    func updateImage(crop: (l: Double, t: Double, r: Double, b: Double), resolution: ResolutionOption, showCursor: Bool) {
        guard isRunning, let st = stream, let cfg = config, sourceSize.width > 0 else { return }
        let geo = Self.geometry(full: sourceSize, scale: pointScale, crop: crop, maxHeight: resolution.maxHeight)
        cfg.sourceRect = geo.rect
        cfg.width = geo.width
        cfg.height = geo.height
        lock.lock()
        let isDisplay = cursorDisplay != 0
        cursorSourceRect = geo.rect
        ownCursor = isDisplay && showCursor
        lastCursorSeq = .max
        lock.unlock()
        if isDisplay { setCursorTracking(showCursor) }
        cfg.showsCursor = isDisplay ? false : showCursor
        st.updateConfiguration(cfg) { [weak self] error in
            DispatchQueue.main.async {
                if let error {
                    self?.status = tr("Не вдалося змінити картинку: \(error.localizedDescription)", "Could not change picture: \(error.localizedDescription)")
                } else {
                    self?.outputSize = "\(geo.width)×\(geo.height)"
                }
            }
        }
    }

    /// Changes FPS live, without restarting.
    func updateFPS(_ f: FPSOption) {
        guard isRunning, let st = stream, let cfg = config else { return }
        if let c = composer {
            c.schedule(deadline: .now(), repeating: Double(f.den) / Double(f.num), leeway: .milliseconds(1))
        }
        cfg.minimumFrameInterval = CMTime(value: CMTimeValue(f.den), timescale: CMTimeScale(f.num))
        st.updateConfiguration(cfg) { [weak self] error in
            if let error {
                DispatchQueue.main.async { self?.status = tr("Не вдалося змінити FPS: \(error.localizedDescription)", "Could not change FPS: \(error.localizedDescription)") }
            }
        }
        lock.lock(); fpsN = f.num; fpsD = f.den; lock.unlock()
    }

    // MARK: NDI send loop

    /// Sends the newest frame at a constant rate (clock_video sender blocks per frame slot).
    /// Static screen → last frame is repeated, so vMix always gets a steady frame rate.
    private func sendLoop() {
        var uyvyInfo = vImage_ARGBToYpCbCr()
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                            YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        let infoOK = vImageConvert_ARGBToYpCbCr_GenerateConversion(
            kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2, &range, &uyvyInfo,
            kvImageARGB8888, kvImage422CbYpCrYp8, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        let permute: [UInt8] = [3, 2, 1, 0]          // BGRA → ARGB
        // Two UYVY buffers: one may still be compressing (async send) while we convert into the other.
        var uyvyBufs: [UnsafeMutableRawPointer?] = [nil, nil]
        var uyvySize = 0
        var cur = 0
        var lastConverted: CVPixelBuffer?
        var inFlight: CVPixelBuffer?            // BGRX frame NDI may still be reading (kept locked)
        var inFlightInst: UnsafeMutableRawPointer?
        let async = ndi_has_async() != 0
        func flush() {
            if let i = inFlightInst { ndi_send_flush(i) }
            if let p = inFlight { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
            inFlight = nil
        }
        defer {
            flush()
            uyvyBufs.forEach { $0?.deallocate() }
        }

        while true {
            lock.lock()
            let run = active
            let pb = latest
            let inst = sender
            let n = fpsN, d = fpsD
            let wantUYVY = useUYVY && infoOK
            lock.unlock()
            if !run { return }
            guard let pb, let inst else {
                Thread.sleep(forTimeInterval: 0.005)
                continue
            }
            inFlightInst = inst
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            let stride = CVPixelBufferGetBytesPerRow(pb)

            if wantUYVY {
                if inFlight != nil { flush() }     // switched from BGRX
                let need = w * 2 * h
                if uyvySize < need {
                    ndi_send_flush(inst)
                    uyvyBufs.forEach { $0?.deallocate() }
                    uyvyBufs = [UnsafeMutableRawPointer.allocate(byteCount: need, alignment: 64),
                                UnsafeMutableRawPointer.allocate(byteCount: need, alignment: 64)]
                    uyvySize = need
                    lastConverted = nil
                }
                if lastConverted !== pb {             // convert only new frames, into the buffer NDI isn't reading
                    let next = 1 - cur
                    CVPixelBufferLockBaseAddress(pb, .readOnly)
                    if let base = CVPixelBufferGetBaseAddress(pb), let dstPtr = uyvyBufs[next] {
                        var src = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: stride)
                        var dst = vImage_Buffer(data: dstPtr, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 2)
                        vImageConvert_ARGB8888To422CbYpCrYp8(&src, &dst, &uyvyInfo, permute, vImage_Flags(kvImageNoFlags))
                    }
                    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                    lastConverted = pb
                    cur = next
                }
                if let dstPtr = uyvyBufs[cur] {
                    let p = dstPtr.assumingMemoryBound(to: UInt8.self)
                    if async { ndi_send_video_uyvy_async(inst, Int32(w), Int32(h), Int32(w * 2), p, n, d) }
                    else { ndi_send_video_uyvy(inst, Int32(w), Int32(h), Int32(w * 2), p, n, d) }
                }
            } else {
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                if let base = CVPixelBufferGetBaseAddress(pb) {
                    let p = base.assumingMemoryBound(to: UInt8.self)
                    if async {
                        ndi_send_video_bgrx_async(inst, Int32(w), Int32(h), Int32(stride), p, n, d)
                        // The previous frame is finished once this call returned — release it now.
                        if let prev = inFlight { CVPixelBufferUnlockBaseAddress(prev, .readOnly) }
                        inFlight = pb
                    } else {
                        ndi_send_video_bgrx(inst, Int32(w), Int32(h), Int32(stride), p, n, d)
                        CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                    }
                } else {
                    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                }
            }
            lock.lock(); sentCount += 1; lock.unlock()
        }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let raw = info[.status] as? Int,
              let frameStatus = SCFrameStatus(rawValue: raw),
              frameStatus == .complete,
              let pb = sb.imageBuffer else { return }
        lock.lock()
        capturedCount += 1
        if ownCursor {                     // the composer publishes this frame with the pointer drawn on
            rawLatest = pb
            rawDirty = true
            lock.unlock()
            return
        }
        rawLatest = pb
        latest = pb
        let syph = syphon
        let flip = syphonFlip
        let consumers = Array(taps.values)
        lock.unlock()
        if let syph { syphon_publish(syph, pb, flip ? 1 : 0) }
        consumers.forEach { $0(pb) }
    }

    // MARK: Own cursor

    private func setCursorTracking(_ on: Bool) {
        guard on != trackingCursor else { return }
        trackingCursor = on
        on ? CursorTracker.shared.retain() : CursorTracker.shared.release()
    }

    private func startComposer(fps: FPSOption) {
        lock.lock(); let want = ownCursor; lock.unlock()
        setCursorTracking(want)
        let t = DispatchSource.makeTimerSource(queue: composeQueue)
        t.schedule(deadline: .now(), repeating: Double(fps.den) / Double(fps.num), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.composeTick() }
        composer = t
        t.resume()
    }

    private func stopComposer() {
        composer?.cancel()
        composer = nil
        composeQueue.sync {}
        DispatchQueue.main.async { self.setCursorTracking(false) }
    }

    /// Re-draws the newest frame with the pointer when the frame or the pointer changed.
    private func composeTick() {
        lock.lock()
        guard active, ownCursor, let raw = rawLatest else { lock.unlock(); return }
        let dirty = rawDirty
        rawDirty = false
        let disp = cursorDisplay
        let rect = cursorSourceRect
        let lastSeq = lastCursorSeq
        lock.unlock()

        let cur = CursorTracker.shared.snapshot
        guard dirty || cur.seq != lastSeq else { return }
        guard let out = compositor.compose(raw, cursor: cur, displayBounds: CGDisplayBounds(disp), sourceRect: rect) else { return }

        lock.lock()
        guard active, ownCursor else { lock.unlock(); return }
        lastCursorSeq = cur.seq
        latest = out
        let syph = syphon
        let flip = syphonFlip
        let consumers = Array(taps.values)
        lock.unlock()
        if let syph { syphon_publish(syph, out, flip ? 1 : 0) }
        consumers.forEach { $0(out) }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            self.status = tr("Захоплення зупинилося: \(error.localizedDescription)", "Capture stopped: \(error.localizedDescription)")
            if self.ownsAudio { self.mixer?.stop(); self.ownsAudio = false }
            self.stream = nil
            self.config = nil
            self.statsTimer?.invalidate()
            self.statsTimer = nil
            if self.isRunning && !self.isBusy {
                self.isBusy = true
                self.teardown()
            }
        }
    }

    // MARK: Stats

    private func startStats() {
        var last = Date()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            let dt = now.timeIntervalSince(last)
            last = now
            self.lock.lock()
            let c = self.capturedCount, s = self.sentCount
            self.capturedCount = 0
            self.sentCount = 0
            let inst = self.sender
            let syph = self.syphon
            self.lock.unlock()
            self.captureFPS = Double(c) / dt
            self.sendFPS = Double(s) / dt
            if let inst {
                self.connections = Int(ndi_send_connections(inst))
                var p: Int32 = 0, v: Int32 = 0
                if ndi_send_tally(inst, &p, &v) != 0 {
                    if self.onProgram != (p != 0) { self.onProgram = p != 0 }
                    if self.onPreview != (v != 0) { self.onPreview = v != 0 }
                }
                if self.ndiFullName.isEmpty { self.ndiFullName = String(cString: ndi_send_source_name(inst)) }
            }
            self.syphonClients = syph.map { syphon_has_clients($0) != 0 } ?? false
        }
    }
}
