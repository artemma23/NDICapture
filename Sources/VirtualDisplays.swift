import AppKit
import Combine
import Foundation

// MARK: - Virtual displays
//
// Extra screens that exist only in software — put PowerPoint / Keynote / a PDF there and
// the app captures that screen straight into NDI + Syphon for Resolume. Created through macOS's
// own CGVirtualDisplay (see vdisplay_bridge.m). They live while NDI Capture runs.

struct VDResolution: Hashable, Identifiable {
    let w: Int, h: Int
    var id: String { "\(w)x\(h)" }
    var label: String { "\(w)×\(h)" + (h == 1080 ? " (Full HD)" : h == 2160 ? " (4K)" : h == 720 ? " (HD)" : "") }
    static let presets: [VDResolution] = [
        .init(w: 1280, h: 720), .init(w: 1920, h: 1080), .init(w: 1920, h: 1200),
        .init(w: 2560, h: 1440), .init(w: 3840, h: 2160),
    ]
}

struct VDConfig: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Virtual Display 1"
    var width = 1920
    var height = 1080
    /// Frame rate of the user's project (Resolume, OBS, vMix, ProPresenter, OpenMix…). The capture runs at
    /// this rate; the display itself runs at a smooth multiple of it (25p → 50 Hz, 29.97p → 59.94 Hz, 30p → 60 Hz).
    var fps = 50.0
    var displayHz: Double { fps < 40 ? fps * 2 : fps }
    var hidpi = false
    var side = 0                 // 0 right, 1 left, 2 top, 3 bottom, 4 top-left, 5 top-right, 6 bottom-left, 7 bottom-right
    var enabled = false          // the display exists
    var autoCapture = true       // create/start an NDI + Syphon source for it
    var serial: UInt32 = UInt32.random(in: 0x1000...0xFFFFFF)

    struct ProjectRate: Hashable { let label: String; let fps: Double }
    static let projectRates: [ProjectRate] = [
        .init(label: "25p", fps: 25), .init(label: "29.97p", fps: 29.97), .init(label: "30p", fps: 30),
        .init(label: "50p", fps: 50), .init(label: "59.94p", fps: 59.94), .init(label: "60p", fps: 60),
    ]

    init() {}

    // Settings saved by older builds have `hz` (display rate) instead of `fps` — read both.
    private enum CodingKeys: String, CodingKey { case id, name, width, height, fps, hz, hidpi, side, enabled, autoCapture, serial }
    init(from dec: Decoder) throws {
        let c = try dec.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? width
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? height
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? c.decodeIfPresent(Double.self, forKey: .hz) ?? 50
        hidpi = try c.decodeIfPresent(Bool.self, forKey: .hidpi) ?? false
        side = try c.decodeIfPresent(Int.self, forKey: .side) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        autoCapture = try c.decodeIfPresent(Bool.self, forKey: .autoCapture) ?? true
        serial = try c.decodeIfPresent(UInt32.self, forKey: .serial) ?? serial
    }
    func encode(to enc: Encoder) throws {
        var c = enc.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(fps, forKey: .fps)
        try c.encode(hidpi, forKey: .hidpi)
        try c.encode(side, forKey: .side)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(autoCapture, forKey: .autoCapture)
        try c.encode(serial, forKey: .serial)
    }
}

final class VirtualDisplay: ObservableObject, Identifiable {
    let id: UUID
    @Published var config: VDConfig { didSet { onChange?(self, oldValue) } }
    @Published var displayID: CGDirectDisplayID = 0
    @Published var status = ""
    var onChange: ((VirtualDisplay, VDConfig) -> Void)?

    init(config: VDConfig) {
        self.id = config.id
        self.config = config
    }
}

final class VirtualDisplayManager: ObservableObject {
    @Published var displays: [VirtualDisplay] = []
    @Published var selectedID: UUID?
    weak var controller: AppController?
    let supported = vd_supported() != 0

    private let key = "vdisplays.v1"
    private var applyWork: [UUID: DispatchWorkItem] = [:]

    var selected: VirtualDisplay? { displays.first { $0.id == selectedID } ?? displays.first }
    var anyEnabled: Bool { displays.contains { $0.config.enabled } }

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([VDConfig].self, from: data) {
            displays = list.map(make)
        }
    }

    /// At launch: bring back the displays that were on.
    func restore() {
        guard supported else { return }
        for d in displays where d.config.enabled { create(d) }
    }

    func add() {
        var c = VDConfig()
        var i = displays.count + 1
        let names = Set(displays.map { $0.config.name.lowercased() } + (controller?.channels.map { $0.config.name.lowercased() } ?? []))
        while names.contains(tr("Віртуальний екран \(i)", "Virtual Display \(i)").lowercased()) { i += 1 }
        c.name = tr("Віртуальний екран \(i)", "Virtual Display \(i)")
        c.side = displays.count % 2 == 0 ? 0 : 1
        let d = make(c)
        displays.append(d)
        selectedID = d.id
        save()
    }

    func remove(_ d: VirtualDisplay) {
        destroy(d, stopCapture: true)
        let name = d.config.name
        displays.removeAll { $0 === d }
        controller?.removeVirtualCapture(name: name)
        if selectedID == d.id { selectedID = displays.first?.id }
        save()
    }

    func shutdown() {
        for d in displays where d.displayID != 0 { vd_destroy(d.displayID) }
    }

    // MARK: Internals

    private func make(_ c: VDConfig) -> VirtualDisplay {
        let d = VirtualDisplay(config: c)
        d.onChange = { [weak self] d, old in self?.changed(d, old: old) }
        return d
    }

    private func save() {
        if let data = try? JSONEncoder().encode(displays.map { $0.config }) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func changed(_ d: VirtualDisplay, old: VDConfig) {
        save()
        let c = d.config
        if c.enabled != old.enabled {
            c.enabled ? create(d) : destroy(d, stopCapture: true)
            return
        }
        guard c.enabled, d.displayID != 0 else { return }
        if c.fps != old.fps && c.displayHz == old.displayHz && c.width == old.width && c.height == old.height && c.hidpi == old.hidpi {
            linkCapture(d)          // same screen, only the capture rate changes (e.g. 50p → 25p)
            describe(d)
        }
        if c.width != old.width || c.height != old.height || c.displayHz != old.displayHz || c.hidpi != old.hidpi {
            // Debounced: picking from a menu shouldn't rebuild the screen twice.
            applyWork[d.id]?.cancel()
            let w = DispatchWorkItem { [weak self, weak d] in
                guard let self, let d else { return }
                if vd_apply(d.displayID, Int32(d.config.width), Int32(d.config.height), d.config.displayHz, d.config.hidpi ? 1 : 0) == 0 {
                    // Some macOS versions don't take new settings on a live display — recreate it.
                    self.destroy(d, stopCapture: false)
                    self.create(d)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { _ = vd_place(d.displayID, Int32(d.config.side)) }
                    self.linkCapture(d)
                }
                self.describe(d)
            }
            applyWork[d.id] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
        if c.side != old.side { _ = vd_place(d.displayID, Int32(c.side)) }
        if c.name != old.name {
            controller?.renameVirtualCapture(from: old.name, to: c.name)
            describe(d)
        }
        if c.autoCapture != old.autoCapture {
            c.autoCapture ? linkCapture(d) : controller?.stopVirtualCapture(name: c.name)
        }
    }

    private func create(_ d: VirtualDisplay) {
        guard supported else {
            d.status = tr("Ця версія macOS не дає створювати віртуальні екрани", "This macOS version can't create virtual displays")
            return
        }
        guard d.displayID == 0 else { return }
        let c = d.config
        let id = vd_create(c.name, Int32(c.width), Int32(c.height), c.displayHz, c.hidpi ? 1 : 0, c.serial)
        guard id != 0 else {
            d.status = tr("Не вдалося створити екран", "Could not create the display")
            Log.write("virtual display: create failed (\(c.width)x\(c.height)@\(c.displayHz))")
            return
        }
        d.displayID = id
        Log.write("virtual display: \"\(c.name)\" id \(id), \(c.width)x\(c.height)@\(c.displayHz) Hz, project \(c.fps)p\(c.hidpi ? " HiDPI" : "")")
        describe(d)
        // Give WindowServer a moment to add the screen, then put it on the chosen side and capture it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak d] in
            guard let self, let d, d.displayID == id else { return }
            _ = vd_place(id, Int32(d.config.side))
            self.linkCapture(d)
        }
    }

    private func destroy(_ d: VirtualDisplay, stopCapture: Bool) {
        if stopCapture { controller?.stopVirtualCapture(name: d.config.name) }
        if d.displayID != 0 {
            vd_destroy(d.displayID)
            Log.write("virtual display: \"\(d.config.name)\" removed")
        }
        d.displayID = 0
        describe(d)
    }

    private func linkCapture(_ d: VirtualDisplay) {
        guard d.config.autoCapture, d.displayID != 0 else { return }
        controller?.captureVirtualDisplay(name: d.config.name, displayID: d.displayID, hz: d.config.fps, height: d.config.height)
    }

    private func describe(_ d: VirtualDisplay) {
        if d.displayID == 0 {
            if d.status.isEmpty || d.config.enabled == false { d.status = tr("Вимкнено", "Off") }
            return
        }
        let c = d.config
        func num(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v) }
        d.status = tr("Працює: \(c.width)×\(c.height), екран \(num(c.displayHz)) Гц", "On: \(c.width)×\(c.height), display \(num(c.displayHz)) Hz")
            + (c.autoCapture ? tr(" · захоплення \(num(c.fps))p як «\(c.name)»", " · capture \(num(c.fps))p as “\(c.name)”") : "")
    }
}
