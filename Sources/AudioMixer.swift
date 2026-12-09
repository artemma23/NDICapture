import AppKit
import AVFoundation
import CoreMedia
import Foundation
import QuartzCore
import ScreenCaptureKit

// MARK: - Ring buffer (stereo, planar float)

/// Thread-safe planar float ring buffer with a small jitter buffer, used per audio source.
final class AudioRing {
    let channels: Int
    let capacity: Int
    private var data: [Float]
    private var readPos = 0
    private var count = 0
    private var primed = false
    private let lock = NSLock()

    /// Start reading only after this many frames are buffered (≈30 ms at 48 kHz).
    static let prime = 1440
    /// Drop old audio if more than this is buffered (≈120 ms) to keep latency low.
    static let maxLatency = 5760

    init(channels: Int = 2, capacity: Int = 48000) {
        self.channels = channels
        self.capacity = capacity
        data = [Float](repeating: 0, count: channels * capacity)
    }

    func reset() {
        lock.lock(); readPos = 0; count = 0; primed = false; lock.unlock()
    }

    /// `src(c)` returns a pointer to channel c's `frames` samples.
    func write(frames: Int, src: (Int) -> UnsafePointer<Float>?) {
        guard frames > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        let n = min(frames, capacity)
        // Overflow → drop oldest.
        if count + n > capacity {
            let drop = count + n - capacity
            readPos = (readPos + drop) % capacity
            count -= drop
        }
        var writePos = (readPos + count) % capacity
        var remaining = n
        var srcOffset = frames - n
        while remaining > 0 {
            let chunk = min(remaining, capacity - writePos)
            data.withUnsafeMutableBufferPointer { buf in
                for c in 0..<channels {
                    let dst = buf.baseAddress! + c * capacity + writePos
                    if let s = src(min(c, channels - 1)) {
                        dst.update(from: s + srcOffset, count: chunk)
                    } else {
                        dst.update(repeating: 0, count: chunk)
                    }
                }
            }
            writePos = (writePos + chunk) % capacity
            srcOffset += chunk
            remaining -= chunk
        }
        count += n
    }

    /// Adds `frames` samples × gain into planar `out` (channel stride = `frames`). Returns peak.
    func mixInto(_ out: UnsafeMutablePointer<Float>, frames: Int, gain: Float) -> Float {
        lock.lock()
        defer { lock.unlock() }
        if !primed {
            if count < AudioRing.prime { return 0 }
            primed = true
        }
        if count > AudioRing.maxLatency + frames {
            let drop = count - (AudioRing.prime + frames)
            readPos = (readPos + drop) % capacity
            count -= drop
        }
        let n = min(frames, count)
        if n < frames { primed = false }        // underrun → re-prime
        var peak: Float = 0
        data.withUnsafeBufferPointer { buf in
            for c in 0..<channels {
                var rp = readPos
                let base = buf.baseAddress! + c * capacity
                let o = out + c * frames
                for i in 0..<n {
                    let v = base[rp] * gain
                    o[i] += v
                    let a = abs(v)
                    if a > peak { peak = a }
                    rp += 1
                    if rp == capacity { rp = 0 }
                }
            }
        }
        readPos = (readPos + n) % capacity
        count -= n
        return peak
    }
}

// MARK: - Audio source

final class AudioSource: NSObject, ObservableObject, Identifiable, SCStreamOutput, SCStreamDelegate {
    let id: String              // bundle id, or "__system__"
    let name: String
    let isSystem: Bool
    var pid: pid_t

    @Published var enabled: Bool { didSet { onChange?(self) } }
    @Published var volume: Double { didSet { updateGain(); onChange?(self) } }
    @Published var muted: Bool { didSet { updateGain(); onChange?(self) } }
    @Published var level: Float = 0

    var onChange: ((AudioSource) -> Void)?

    let ring = AudioRing()
    var stream: SCStream?
    private let lock = NSLock()
    private var gain: Float = 1
    private var peakAccum: Float = 0
    private var scratch: [Float] = []
    private let queue: DispatchQueue

    init(id: String, name: String, pid: pid_t, isSystem: Bool, enabled: Bool, volume: Double, muted: Bool) {
        self.id = id
        self.name = name
        self.pid = pid
        self.isSystem = isSystem
        self.enabled = enabled
        self.volume = volume
        self.muted = muted
        queue = DispatchQueue(label: "ndicapture.audio.\(id)", qos: .userInteractive)
        super.init()
        updateGain()
    }

    private func updateGain() {
        lock.lock(); gain = muted ? 0 : Float(max(0, min(1, volume))); lock.unlock()
    }

    var currentGain: Float { lock.lock(); defer { lock.unlock() }; return gain }

    func addPeak(_ p: Float) {
        lock.lock(); peakAccum = max(peakAccum, p); lock.unlock()
    }

    func takePeak() -> Float {
        lock.lock(); defer { lock.unlock() }
        let p = peakAccum; peakAccum = 0; return p
    }

    // Start an audio-only capture stream with the given filter.
    func start(filter: SCContentFilter) {
        stop()
        ring.reset()
        let cfg = SCStreamConfiguration()
        cfg.width = 2
        cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        cfg.showsCursor = false
        cfg.capturesAudio = true
        cfg.sampleRate = 48000
        cfg.channelCount = 2
        cfg.excludesCurrentProcessAudio = true
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)   // tiny, ignored
        } catch { return }
        stream = s
        s.startCapture { [weak self] err in
            if err != nil { DispatchQueue.main.async { self?.stream = nil } }
        }
    }

    func stop() {
        if let s = stream { s.stopCapture { _ in } }
        stream = nil
        DispatchQueue.main.async { self.level = 0 }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sb.isValid,
              let fmt = sb.formatDescription,
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmt) else { return }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0, asbd.mBitsPerChannel == 32 else { return }
        let frames = CMSampleBufferGetNumSamples(sb)
        let ch = Int(asbd.mChannelsPerFrame)
        guard frames > 0, ch > 0 else { return }

        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard needed > 0 else { return }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
        defer { raw.deallocate() }
        let abl = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: abl, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &block) == noErr else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        if asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 {
            ring.write(frames: frames) { c in
                guard c < buffers.count, let p = buffers[c].mData else { return nil }
                return UnsafePointer(p.assumingMemoryBound(to: Float.self))
            }
        } else if let src = buffers.first?.mData?.assumingMemoryBound(to: Float.self) {
            if scratch.count < ch * frames { scratch = [Float](repeating: 0, count: ch * frames) }
            scratch.withUnsafeMutableBufferPointer { s in
                for i in 0..<frames { for c in 0..<ch { s[c * frames + i] = src[i * ch + c] } }
                let base = UnsafePointer(s.baseAddress!)
                ring.write(frames: frames) { c in c < ch ? base + c * frames : nil }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.stream = nil; self.level = 0 }
    }
}

// MARK: - Mixer

enum AudioMode: String, CaseIterable, Identifiable {
    case all, apps
    var id: String { rawValue }
    var title: String { self == .all ? tr("Весь звук системи", "All system audio") : tr("Обрати програми", "Choose apps") }
}

final class AudioMixer: ObservableObject {
    @Published var mode: AudioMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: K.audioMode); restartIfRunning(); refreshActive() }
    }
    @Published var masterVolume: Double {
        didSet { UserDefaults.standard.set(masterVolume, forKey: K.masterVolume); updateMaster() }
    }
    @Published var masterMuted: Bool {
        didSet { UserDefaults.standard.set(masterMuted, forKey: K.masterMuted); updateMaster() }
    }
    @Published var masterLevel: Float = 0
    @Published var apps: [AudioSource] = []
    @Published private(set) var isRunning = false

    let system: AudioSource

    private var display: SCDisplay?
    private var content: SCShareableContent?
    private var senderProvider: (() -> UnsafeMutableRawPointer?)?
    private let mixQueue = DispatchQueue(label: "ndicapture.mix", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var meterTimer: Timer?
    private var startTime: CFTimeInterval = 0
    private var produced: Int = 0
    private var mixBuf: [Float] = []
    private let lock = NSLock()
    private var masterGain: Float = 1
    private var masterPeak: Float = 0
    private var activeSnapshot: [AudioSource] = []   // read by the mix thread under `lock`
    private let sampleRate = 48000

    init() {
        let d = UserDefaults.standard
        mode = AudioMode(rawValue: d.string(forKey: K.audioMode) ?? "") ?? .all
        masterVolume = d.object(forKey: K.masterVolume) as? Double ?? 1
        masterMuted = d.bool(forKey: K.masterMuted)
        let sv = (d.dictionary(forKey: K.appVolumes) as? [String: Double])?["__system__"] ?? 1
        system = AudioSource(id: "__system__", name: tr("Весь звук системи", "All system audio"), pid: 0, isSystem: true,
                             enabled: true, volume: sv, muted: false)
        system.onChange = { [weak self] s in self?.sourceChanged(s) }
        updateMaster()
    }

    private func updateMaster() {
        lock.lock(); masterGain = masterMuted ? 0 : Float(max(0, min(1, masterVolume))); lock.unlock()
    }

    /// Rebuilds the list of apps that can be selected (regular apps only).
    func refreshApps(from c: SCShareableContent) {
        content = c
        let d = UserDefaults.standard
        let vols = d.dictionary(forKey: K.appVolumes) as? [String: Double] ?? [:]
        let enabledIDs = Set(d.stringArray(forKey: K.appEnabled) ?? [])
        let myPID = ProcessInfo.processInfo.processIdentifier
        let regular = Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .map { $0.processIdentifier })

        var result: [AudioSource] = []
        var seen = Set<String>()
        for a in c.applications where regular.contains(a.processID) && a.processID != myPID {
            let bid = a.bundleIdentifier.isEmpty ? a.applicationName : a.bundleIdentifier
            guard !seen.contains(bid) else { continue }
            seen.insert(bid)
            if let existing = apps.first(where: { $0.id == bid }) {
                existing.pid = a.processID
                result.append(existing)
            } else {
                let s = AudioSource(id: bid, name: a.applicationName, pid: a.processID, isSystem: false,
                                    enabled: enabledIDs.contains(bid), volume: vols[bid] ?? 1, muted: false)
                s.onChange = { [weak self] src in self?.sourceChanged(src) }
                result.append(s)
            }
        }
        // Keep running sources that vanished from the list out of the mix.
        for old in apps where !result.contains(where: { $0 === old }) { old.stop() }
        apps = result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        refreshActive()
    }

    /// Main thread: publishes the list of sources the mix thread should read.
    private func refreshActive() {
        let list = mode == .all ? [system] : apps.filter { $0.enabled }
        lock.lock(); activeSnapshot = list; lock.unlock()
    }

    private func sourceChanged(_ s: AudioSource) {
        let d = UserDefaults.standard
        var vols = d.dictionary(forKey: K.appVolumes) as? [String: Double] ?? [:]
        vols[s.id] = s.volume
        d.set(vols, forKey: K.appVolumes)
        if !s.isSystem {
            var en = Set(d.stringArray(forKey: K.appEnabled) ?? [])
            if s.enabled { en.insert(s.id) } else { en.remove(s.id) }
            d.set(Array(en), forKey: K.appEnabled)
            refreshActive()
        }
        guard isRunning, mode == .apps, !s.isSystem else { return }
        // Start/stop this app's stream live when it is toggled.
        if s.enabled && s.stream == nil { startStream(for: s) }
        if !s.enabled && s.stream != nil { s.stop() }
    }

    func setVolume(appNamed name: String, _ v: Double) {
        let n = name.lowercased()
        if let s = apps.first(where: { $0.name.lowercased() == n || $0.id.lowercased() == n }) {
            s.volume = max(0, min(1, v))
        }
    }

    // MARK: Run

    func start(content c: SCShareableContent, display d: SCDisplay, sender: @escaping () -> UnsafeMutableRawPointer?) {
        stop()
        content = c
        display = d
        senderProvider = sender
        isRunning = true
        refreshActive()
        startStreams()
        startTime = CACurrentMediaTime()
        produced = 0
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: mixQueue)
        t.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.mixTick() }
        timer = t
        t.resume()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            self?.updateMeters()
        }
    }

    /// Stops everything; after return the mixer no longer touches the NDI sender.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.cancel()
        timer = nil
        mixQueue.sync {}
        meterTimer?.invalidate()
        meterTimer = nil
        system.stop()
        apps.forEach { $0.stop() }
        senderProvider = nil
        masterLevel = 0
    }

    private func restartIfRunning() {
        guard isRunning else { return }
        system.stop()
        apps.forEach { $0.stop() }
        startStreams()
    }

    private func startStreams() {
        guard let c = content, let d = display else { return }
        switch mode {
        case .all:
            let own = c.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            system.start(filter: SCContentFilter(display: d, excludingApplications: own, exceptingWindows: []))
        case .apps:
            for s in apps where s.enabled { startStream(for: s) }
        }
    }

    private func startStream(for s: AudioSource) {
        guard let c = content, let d = display,
              let app = c.applications.first(where: { $0.processID == s.pid }) else { return }
        s.start(filter: SCContentFilter(display: d, including: [app], exceptingWindows: []))
    }

    private func mixTick() {
        guard let sender = senderProvider?() else { return }
        let elapsed = CACurrentMediaTime() - startTime
        var owed = Int(elapsed * Double(sampleRate)) - produced
        if owed <= 0 { return }
        if owed > 4800 { produced += owed - 4800; owed = 4800 }   // after a stall, don't burst
        let ch = 2
        if mixBuf.count < ch * owed { mixBuf = [Float](repeating: 0, count: ch * owed) }

        lock.lock()
        let mg = masterGain
        let sources = activeSnapshot
        lock.unlock()

        mixBuf.withUnsafeMutableBufferPointer { buf in
            let out = buf.baseAddress!
            out.update(repeating: 0, count: ch * owed)
            for s in sources {
                let p = s.ring.mixInto(out, frames: owed, gain: s.currentGain)
                s.addPeak(p)
            }
            var peak: Float = 0
            for i in 0..<(ch * owed) {
                var v = out[i] * mg
                if v > 1 { v = 1 } else if v < -1 { v = -1 }
                out[i] = v
                let a = abs(v)
                if a > peak { peak = a }
            }
            lock.lock(); masterPeak = max(masterPeak, peak); lock.unlock()
            ndi_send_audio_planar(sender, Int32(sampleRate), Int32(ch), Int32(owed), out, Int32(owed * 4))
        }
        produced += owed
    }

    private func updateMeters() {
        lock.lock(); let mp = masterPeak; masterPeak = 0; lock.unlock()
        masterLevel = max(mp, masterLevel * 0.8)
        for s in [system] + apps {
            let p = s.takePeak()
            let v = max(p, s.level * 0.8)
            if abs(v - s.level) > 0.002 { s.level = v }
        }
    }
}
