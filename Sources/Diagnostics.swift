import AppKit
import Darwin
import Foundation

// MARK: - Log file
// ~/Library/Logs/NDICapture/NDICapture.log, plus a copy next to the app when it runs from a
// build folder (not /Applications) — handy for checking a test run.

enum Log {
    private static let queue = DispatchQueue(label: "ndicapture.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
    private static let files: [URL] = {
        var urls: [URL] = []
        let fm = FileManager.default
        if let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
            let dir = lib.appendingPathComponent("Logs/NDICapture", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            urls.append(dir.appendingPathComponent("NDICapture.log"))
        }
        let bundleDir = Bundle.main.bundleURL.deletingLastPathComponent()
        if !bundleDir.path.hasPrefix("/Applications") && fm.isWritableFile(atPath: bundleDir.path) {
            urls.append(bundleDir.appendingPathComponent("NDICapture.log"))
        }
        for u in urls {   // start fresh each launch, keep the previous one
            let old = u.deletingPathExtension().appendingPathExtension("previous.log")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: u, to: old)
        }
        return urls
    }()

    static func write(_ s: String) {
        let line = "\(formatter.string(from: Date()))  \(s)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            for u in files {
                if let h = try? FileHandle(forWritingTo: u) {
                    h.seekToEndOfFile()
                    h.write(data)
                    try? h.close()
                } else {
                    try? data.write(to: u)
                }
            }
        }
    }
}

// MARK: - Every 10 s: what each source really sends, the virtual displays' real modes, CPU and memory

final class Diagnostics {
    private var timer: Timer?
    private var lastRusage = rusage()
    private var lastWall = Date()
    private var lastTicks: (busy: UInt64, total: UInt64) = (0, 0)
    weak var controller: AppController?

    func start(_ c: AppController) {
        controller = c
        let v = ProcessInfo.processInfo.operatingSystemVersion
        Log.write("NDI Capture for Mac v\(AppInfo.version) build \(AppInfo.build) (\(AppInfo.buildDate)), macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(ProcessInfo.processInfo.activeProcessorCount) cores")
        getrusage(RUSAGE_SELF, &lastRusage)
        lastTicks = systemTicks()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func systemTicks() -> (busy: UInt64, total: UInt64) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return (0, 0) }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + sys + nice, user + sys + nice + idle)
    }

    private func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private func tick() {
        guard let c = controller else { return }
        // CPU
        var ru = rusage()
        getrusage(RUSAGE_SELF, &ru)
        let now = Date()
        func secs(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        let used = secs(ru.ru_utime) + secs(ru.ru_stime) - secs(lastRusage.ru_utime) - secs(lastRusage.ru_stime)
        let wall = now.timeIntervalSince(lastWall)
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        let appCPU = wall > 0 ? used / wall / cores * 100 : 0
        lastRusage = ru
        lastWall = now
        let t = systemTicks()
        let dBusy = Double(t.busy &- lastTicks.busy), dTotal = Double(t.total &- lastTicks.total)
        let sysCPU = dTotal > 0 ? dBusy / dTotal * 100 : 0
        lastTicks = t
        let cpu = String(format: "CPU system %.0f%% / this app %.0f%%, memory %.0f MB", sysCPU, appCPU, memoryMB())

        let live = c.channels.filter { $0.engine.isRunning }
        if live.isEmpty && !c.virtualDisplays.anyEnabled { return }
        for ch in live {
            let e = ch.engine
            Log.write(String(format: "[%@] target %@ fps: NDI out %.1f fps, new frames %.1f/s, %@, receivers %ld%@ · %@",
                             ch.config.name, ch.config.fps.label, e.sendFPS, e.captureFPS, e.outputSize, e.connections,
                             ch.config.syphonEnabled ? (e.syphonClients ? ", Syphon: in use" : ", Syphon: no clients") : "", cpu))
        }
        for d in c.virtualDisplays.displays where d.displayID != 0 {
            if let m = CGDisplayCopyDisplayMode(d.displayID) {
                Log.write(String(format: "virtual display \"%@\": %ldx%ld points, %ldx%ld pixels, %.2f Hz (asked %ldx%ld @ %.2f)%@",
                                 d.config.name, m.width, m.height, m.pixelWidth, m.pixelHeight, m.refreshRate,
                                 d.config.width, d.config.height, d.config.displayHz, live.isEmpty ? " · " + cpu : ""))
            } else {
                Log.write("virtual display \"\(d.config.name)\": id \(d.displayID) — no mode (display gone?)")
            }
        }
    }
}
