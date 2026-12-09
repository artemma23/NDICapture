import AppKit
import Foundation
import ScreenCaptureKit

// MARK: - Shared list of capturable screens / apps / windows

final class SourceCatalog: ObservableObject {
    @Published var items: [SourceItem] = []
    @Published var summary = ""
    private(set) var content: SCShareableContent?
    var onContent: ((SCShareableContent) -> Void)?
    private let myPID = ProcessInfo.processInfo.processIdentifier

    func item(id: String) -> SourceItem? { items.first { $0.id == id } }

    /// Re-reads displays, apps and windows. Calls back on main with the content (nil on failure).
    func refresh(completion: ((SCShareableContent?) -> Void)? = nil) {
        Task {
            do {
                let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                var items: [SourceItem] = []
                for (i, d) in c.displays.enumerated() {
                    items.append(SourceItem(id: "d\(d.displayID)", kind: .display(d.displayID), group: .display,
                                            title: tr("Екран \(i + 1) — \(d.width)×\(d.height)", "Display \(i + 1) — \(d.width)×\(d.height)")))
                }
                let windows = c.windows.filter {
                    $0.owningApplication?.processID != myPID && $0.windowLayer == 0 &&
                    $0.frame.width >= 120 && $0.frame.height >= 80
                }
                let appPIDs = Set(windows.compactMap { $0.owningApplication?.processID })
                let apps = c.applications
                    .filter { appPIDs.contains($0.processID) && !$0.applicationName.isEmpty }
                    .sorted { $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending }
                for a in apps {
                    items.append(SourceItem(id: "a\(a.processID)", kind: .app(a.processID), group: .app,
                                            title: a.applicationName))
                }
                for w in windows.sorted(by: { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }) {
                    let app = w.owningApplication?.applicationName ?? "?"
                    let t = (w.title ?? "").isEmpty ? tr("(без назви)", "(untitled)") : w.title!
                    items.append(SourceItem(id: "w\(w.windowID)", kind: .window(w.windowID), group: .window,
                                            title: "\(app) — \(t)"))
                }
                await MainActor.run {
                    self.content = c
                    self.items = items
                    self.summary = tr("Знайдено: \(c.displays.count) екр., \(apps.count) застос., \(windows.count) вікон", "Found: \(c.displays.count) displays, \(apps.count) apps, \(windows.count) windows")
                    self.onContent?(c)
                    completion?(c)
                }
            } catch {
                await MainActor.run {
                    self.summary = tr("Немає доступу до запису екрана: \(error.localizedDescription)", "No screen recording access: \(error.localizedDescription)")
                    completion?(nil)
                }
            }
        }
    }
}

// MARK: - Settings of one source

struct SourceConfig: Codable, Equatable {
    var name = "Mac Capture"
    var sourceID = ""
    var fpsIndex = 6            // 30 fps
    var customFPS = 30
    var resIndex = 3            // 1080p
    var showCursor = true
    var ndiEnabled = true
    var syphonEnabled = true
    var syphonFlip = true
    var uyvy = false
    var cropL = 0.0, cropT = 0.0, cropR = 0.0, cropB = 0.0

    var fps: FPSOption {
        if fpsIndex >= 0 && fpsIndex < FPSOption.presets.count { return FPSOption.presets[fpsIndex] }
        let v = Int32(min(240, max(1, customFPS)))
        return FPSOption(label: "\(v)", num: v, den: 1)
    }

    var resolution: ResolutionOption {
        ResolutionOption.presets[min(max(resIndex, 0), ResolutionOption.presets.count - 1)]
    }

    var crop: (l: Double, t: Double, r: Double, b: Double) { (cropL, cropT, cropR, cropB) }

    func imageEquals(_ o: SourceConfig) -> Bool {
        cropL == o.cropL && cropT == o.cropT && cropR == o.cropR && cropB == o.cropB &&
            resIndex == o.resIndex && showCursor == o.showCursor
    }
}

// MARK: - One NDI/Syphon output channel

final class Channel: ObservableObject, Identifiable {
    let id: UUID
    let engine = CaptureEngine()
    @Published var config: SourceConfig {
        didSet { onConfigChange?(self, oldValue) }
    }
    var onConfigChange: ((Channel, SourceConfig) -> Void)?

    init(id: UUID = UUID(), config: SourceConfig) {
        self.id = id
        self.config = config
    }
}

struct StoredChannel: Codable {
    var id: UUID
    var config: SourceConfig
}
