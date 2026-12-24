import AppKit
import SwiftUI

enum AppInfo {
    static let author = "Artem Z."
    static let feedbackURL = URL(string: "https://t.me/artem2309")!

    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }
    /// Set automatically by build.sh: VERSION file + build counter + build date.
    static var version: String { info["CFBundleShortVersionString"] as? String ?? "?" }
    static var build: String { info["CFBundleVersion"] as? String ?? "?" }
    static var buildDate: String { info["NDIBuildDate"] as? String ?? "" }
}

/// Small "v2.1 · 14" tag next to the app name.
struct VersionTag: View {
    var body: some View {
        Text("v\(AppInfo.version) · \(tr("збірка", "build")) \(AppInfo.build)")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
            .help(AppInfo.buildDate.isEmpty ? "" : tr("Зібрано \(AppInfo.buildDate)", "Built \(AppInfo.buildDate)"))
            .textSelection(.enabled)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Keep living in the menu bar while streaming; quit when the window closes otherwise.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let c = AppController.shared else { return true }
        return !(c.anyRunning || c.canvasManager.anyVisible || c.virtualDisplays.anyEnabled)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppController.shared?.virtualDisplays.shutdown()
    }
}

@main
struct NDICaptureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var controller = AppController()

    var body: some Scene {
        Window("NDI Capture — Created by \(AppInfo.author)", id: "main") {
            RootView()
                .environmentObject(controller)
                .environmentObject(controller.catalog)
                .environmentObject(controller.mixer)
                .environmentObject(controller.obs)
                .environmentObject(controller.canvasManager)
                .environmentObject(controller.virtualDisplays)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 640, height: 800)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About NDI Capture") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .credits: {
                            let t = NSMutableAttributedString(
                                string: "Created by \(AppInfo.author)\n",
                                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)])
                            t.append(NSAttributedString(
                                string: tr("Зворотний зв'язок: Telegram", "Feedback: Telegram"),
                                attributes: [.font: NSFont.systemFont(ofSize: 12), .link: AppInfo.feedbackURL]))
                            return t
                        }(),
                    ])
                }
                Button(tr("Перевірити оновлення…", "Check for Updates…")) {
                    controller.updater.check(userInitiated: true)
                }
            }
        }

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(controller)
                .environmentObject(controller.mixer)
        } label: {
            MenuBarLabel(controller: controller)
        }
    }
}

// MARK: - Menu bar

struct MenuBarLabel: View {
    @ObservedObject var controller: AppController
    var body: some View {
        Image(nsImage: MenuBarIcon.make(live: controller.anyRunning))
    }
}

/// "НДІ" badge for the menu bar: outlined when idle, filled while any source is live.
/// Template image, so macOS tints it for light/dark menu bars automatically.
enum MenuBarIcon {
    static func make(live: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 30, height: 16), flipped: false) { rect in
            let r = rect.insetBy(dx: 1, dy: 1.5)
            let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .heavy),
                .foregroundColor: NSColor.black,
            ]
            let text = "НДІ" as NSString
            let ts = text.size(withAttributes: attrs)
            let p = NSPoint(x: r.midX - ts.width / 2, y: r.midY - ts.height / 2)
            if live {
                NSColor.black.setFill()
                path.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut   // cut the letters out
                text.draw(at: p, withAttributes: attrs)
                NSGraphicsContext.current?.compositingOperation = .sourceOver
            } else {
                NSColor.black.setStroke()
                path.lineWidth = 1.3
                path.stroke()
                text.draw(at: p, withAttributes: attrs)
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var mixer: AudioMixer
    @ObservedObject private var langStore = LangStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(controller.anyRunning ? tr("Зупинити всі джерела", "Stop all sources") : tr("Запустити всі джерела", "Start all sources")) { controller.toggleAll() }
            .keyboardShortcut("s", modifiers: [.command, .option, .control])
        Button(mixer.masterMuted ? tr("Увімкнути звук", "Unmute audio") : tr("Вимкнути звук", "Mute audio")) { mixer.masterMuted.toggle() }
            .keyboardShortcut("m", modifiers: [.command, .option, .control])
        Divider()
        ForEach(controller.channels) { ch in
            MenuChannelItem(channel: ch, engine: ch.engine)
        }
        Button(controller.updater.availableVersion.map { tr("⬆︎ Оновити до v\($0)…", "⬆︎ Update to v\($0)…") }
               ?? tr("Перевірити оновлення…", "Check for Updates…")) {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            controller.updater.check(userInitiated: true)
        }
        Button(tr("Сховати всі полотна", "Hide all canvases")) { controller.canvasManager.hideAll() }
            .keyboardShortcut("c", modifiers: [.command, .option, .control])
        Divider()
        Button(tr("Показати вікно", "Show window")) {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button(tr("Вийти", "Quit")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

struct MenuChannelItem: View {
    @EnvironmentObject var controller: AppController
    @ObservedObject var channel: Channel
    @ObservedObject var engine: CaptureEngine
    var body: some View {
        Button((engine.isRunning ? tr("■ Зупинити: ", "■ Stop: ") : tr("▶ Запустити: ", "▶ Start: ")) + channel.config.name) {
            controller.toggle(channel)
        }
    }
}

// MARK: - Root

struct RootView: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var catalog: SourceCatalog
    @ObservedObject private var langStore = LangStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HeaderBanner()
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            TabView {
                CaptureTab().tabItem { Text(tr("Джерела", "Sources")) }
                CanvasTab().tabItem { Text(tr("Полотна", "Canvases")) }
                VirtualDisplayTab().tabItem { Text(tr("Віртуальні екрани", "Virtual displays")) }
                AudioTab().tabItem { Text(tr("Звук", "Audio")) }
                IntegrationsTab().tabItem { Text(tr("Інтеграції", "Integrations")) }
            }
            .padding(.horizontal, 8)
            Divider()
            ControlBar()
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(minWidth: 600, idealWidth: 640, maxWidth: .infinity, minHeight: 620, idealHeight: 800, maxHeight: .infinity)
        .id(langStore.lang)                       // redraw everything in the new language
        .onChange(of: langStore.lang) { _, _ in catalog.refresh() }   // re-title displays/windows
        .onAppear {
            if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
            catalog.refresh { _ in
                let firstDisplay = catalog.items.first(where: { $0.group == .display })?.id ?? ""
                for ch in controller.channels where ch.config.sourceID.isEmpty {
                    ch.config.sourceID = firstDisplay
                }
            }
        }
    }
}

struct HeaderBanner: View {
    @EnvironmentObject var controller: AppController

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("NDI Capture").font(.title2.weight(.bold))
                    UpdateButton(updater: controller.updater)
                }
                HStack(spacing: 10) {
                    Text("Created by \(AppInfo.author)").foregroundStyle(.secondary)
                    Link(destination: AppInfo.feedbackURL) {
                        Label(tr("Зворотний зв'язок", "Feedback"), systemImage: "paperplane.fill")
                    }
                    .foregroundStyle(Color.accentColor)
                    .help("Telegram: t.me/artem2309")
                }
                .font(.subheadline)
            }
            Spacer()
            NetworkLight(monitor: controller.network)
            LangButton()
            if controller.runningCount > 0 {
                Badge(text: controller.channels.count > 1 ? "LIVE \(controller.runningCount)/\(controller.channels.count)" : "LIVE",
                      color: .orange)
            }
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption.weight(.heavy))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.9), in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(.white)
    }
}

struct ControlBar: View {
    @EnvironmentObject var controller: AppController
    private var liveUser: Int { controller.userChannels.filter { $0.engine.isRunning }.count }

    var body: some View {
        HStack {
            Button(tr("Запустити всі", "Start all")) { controller.startAll() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(liveUser == controller.userChannels.count)
            Button(tr("Зупинити всі", "Stop all")) { controller.stopAll() }
                .controlSize(.large)
                .disabled(controller.runningCount == 0)
            Spacer()
            Text(tr("В ефірі \(liveUser) з \(controller.userChannels.count)", "Live: \(liveUser) of \(controller.userChannels.count)"))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Sources tab

struct CaptureTab: View {
    @EnvironmentObject var controller: AppController

    var body: some View {
        VStack(spacing: 0) {
            ChannelStrip()
            if let ch = controller.selected {
                ChannelEditor(channel: ch, engine: ch.engine)
                    .id(ch.id)
            }
        }
    }
}

struct ChannelStrip: View {
    @EnvironmentObject var controller: AppController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(controller.userChannels) { ch in
                    ChannelChip(channel: ch, engine: ch.engine, selected: ch.id == controller.selected?.id) {
                        controller.selectedID = ch.id
                    }
                }
                Button { controller.addChannel() } label: {
                    Label(tr("Додати", "Add"), systemImage: "plus")
                }
                .help(tr("Додати ще одне джерело (окремий NDI/Syphon-вихід)", "Add another source (separate NDI/Syphon output)"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

struct ChannelChip: View {
    @ObservedObject var channel: Channel
    @ObservedObject var engine: CaptureEngine
    let selected: Bool
    let action: () -> Void

    private var dot: Color {
        if engine.onProgram { return .red }
        if engine.onPreview { return .green }
        if engine.isRunning { return .orange }
        return Color.secondary.opacity(0.5)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(channel.config.name).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(engine.onProgram ? tr("В ефірі vMix (PROGRAM)", "On air in vMix (PROGRAM)") : engine.onPreview ? tr("У прев'ю vMix (PREVIEW)", "In vMix preview (PREVIEW)")
              : engine.isRunning ? tr("Транслюється", "Streaming") : tr("Зупинено", "Stopped"))
    }
}

struct ChannelEditor: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var catalog: SourceCatalog
    @ObservedObject var channel: Channel
    @ObservedObject var engine: CaptureEngine

    private var locked: Bool { engine.isRunning || engine.isBusy }

    var body: some View {
        Form {
            Section {
                HStack {
                    Button(engine.isRunning ? tr("Зупинити", "Stop") : tr("Запустити", "Start")) { controller.toggle(channel) }
                        .disabled(engine.isBusy)
                    if engine.isBusy { ProgressView().controlSize(.small) }
                    if engine.onProgram { Badge(text: "PROGRAM", color: .red) }
                    else if engine.onPreview { Badge(text: "PREVIEW", color: .green) }
                    if engine.syphonClients { Badge(text: "SYPHON", color: .purple) }
                    Spacer()
                    Button(role: .destructive) { controller.removeChannel(channel) } label: {
                        Image(systemName: "trash")
                    }
                    .help(tr("Видалити це джерело", "Remove this source"))
                    .disabled(controller.channels.count < 2)
                }
                Text(engine.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if engine.isRunning {
                    Text(String(format: tr("Вихід NDI: %.0f fps · %@ · приймачів %ld", "NDI out: %.0f fps · %@ · receivers %ld"),
                                engine.sendFPS.rounded(), engine.outputSize, engine.connections))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help(String(format: tr("Нових кадрів з екрана: %.0f/с. macOS надсилає кадр лише коли картинка змінюється; пропуски заповнюються повтором, тому вихід завжди рівний.", "New frames from screen: %.0f/s. macOS only delivers a frame when the picture changes; gaps are filled by repeating, so the output stays steady."), engine.captureFPS))
                }
                if !engine.ndiFullName.isEmpty {
                    Text(tr("NDI-ім'я в мережі: \(engine.ndiFullName)", "NDI name on network: \(engine.ndiFullName)")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }

            Section(tr("Джерело", "Source")) {
                TextField(tr("Ім'я (NDI та Syphon)", "Name (NDI and Syphon)"), text: $channel.config.name)
                if controller.duplicateNames.contains(channel.config.name.lowercased()) {
                    Text(tr("Таке ім'я вже є в іншого джерела — імена мають відрізнятися.", "Another source already uses this name — names must be unique."))
                        .font(.caption).foregroundStyle(.orange)
                }
                Picker(tr("Що захоплювати", "Capture"), selection: $channel.config.sourceID) {
                    if catalog.item(id: channel.config.sourceID) == nil {
                        Text(tr("— обери —", "— choose —")).tag(channel.config.sourceID)
                    }
                    sourceGroup(tr("Екрани", "Displays"), .display)
                    sourceGroup(tr("Застосунки (усі вікна програми)", "Apps (all windows of an app)"), .app)
                    sourceGroup(tr("Окремі вікна", "Single windows"), .window)
                }
                Button(tr("Оновити список", "Refresh list")) { catalog.refresh() }
            }
            .disabled(locked)

            Section(tr("Частота кадрів", "Frame rate")) {
                Picker("FPS", selection: $channel.config.fpsIndex) {
                    ForEach(FPSOption.presets.indices, id: \.self) { i in Text(FPSOption.presets[i].label).tag(i) }
                    Text(tr("Своя…", "Custom…")).tag(-1)
                }
                if channel.config.fpsIndex == -1 {
                    HStack {
                        Text(tr("Своя FPS (1–240)", "Custom FPS (1–240)"))
                        Spacer()
                        TextField("", value: $channel.config.customFPS, format: .number)
                            .frame(width: 70).multilineTextAlignment(.trailing)
                        Stepper("", value: $channel.config.customFPS, in: 1...240).labelsHidden()
                    }
                }
                Text(tr("FPS можна змінювати прямо під час трансляції.", "FPS can be changed while live.")).font(.caption).foregroundStyle(.secondary)
            }

            Section(tr("Виходи", "Outputs")) {
                Toggle(tr("NDI (для vMix, OBS, Resolume по мережі)", "NDI (vMix, OBS, Resolume over the network)"), isOn: $channel.config.ndiEnabled)
                Toggle(tr("Економний режим NDI (UYVY — менше навантаження на CPU та мережу)", "NDI saver mode (UYVY — less CPU and network load)"), isOn: $channel.config.uyvy)
                    .disabled(!channel.config.ndiEnabled)
                Toggle(tr("Syphon (Resolume / OBS на цьому Маці, без затримки)", "Syphon (Resolume / OBS on this Mac, zero latency)"), isOn: $channel.config.syphonEnabled)
                    .disabled(!engine.syphonAvailable)
                if !engine.syphonAvailable {
                    Text(tr("Syphon не зібрався в цій збірці — див. README.", "Syphon was not built in this build — see README.")).font(.caption).foregroundStyle(.orange)
                } else if channel.config.syphonEnabled {
                    Toggle(tr("Перевернути Syphon по вертикалі (якщо в Resolume картинка догори дриґом — вимкни)", "Flip Syphon vertically (turn off if the picture is upside down in Resolume)"),
                           isOn: $channel.config.syphonFlip)
                }
            }
            .disabled(locked)

            Section(tr("Зображення", "Picture")) {
                Picker(tr("Роздільність виходу", "Output resolution"), selection: $channel.config.resIndex) {
                    ForEach(ResolutionOption.presets.indices, id: \.self) { i in Text(ResolutionOption.presets[i].label).tag(i) }
                }
                Toggle(tr("Показувати курсор", "Show cursor"), isOn: $channel.config.showCursor)
                CropRow(title: tr("Обрізати зліва", "Crop left"), value: $channel.config.cropL)
                CropRow(title: tr("Обрізати зверху", "Crop top"), value: $channel.config.cropT)
                CropRow(title: tr("Обрізати справа", "Crop right"), value: $channel.config.cropR)
                CropRow(title: tr("Обрізати знизу", "Crop bottom"), value: $channel.config.cropB)
                if channel.config.cropL + channel.config.cropT + channel.config.cropR + channel.config.cropB > 0 {
                    Button(tr("Скинути обрізку", "Reset crop")) {
                        channel.config.cropL = 0; channel.config.cropT = 0
                        channel.config.cropR = 0; channel.config.cropB = 0
                    }
                }
                Text(tr("Обрізка, роздільність і курсор змінюються прямо в ефірі.", "Crop, resolution and cursor can be changed while live.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func sourceGroup(_ title: String, _ g: SourceGroup) -> some View {
        let items = catalog.items.filter { $0.group == g }
        if !items.isEmpty {
            Section(title) { ForEach(items) { Text($0.title).tag($0.id) } }
        }
    }
}

// MARK: - Canvases tab

struct CanvasTab: View {
    @EnvironmentObject var manager: CanvasManager

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(manager.canvases) { c in
                        CanvasChip(canvas: c, selected: c.id == manager.selected?.id) { manager.selectedID = c.id }
                    }
                    Button { manager.add() } label: { Label(tr("Додати полотно", "Add canvas"), systemImage: "plus") }
                    Spacer(minLength: 0)
                    if manager.anyVisible {
                        Button(tr("Сховати всі", "Hide all")) { manager.hideAll() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            if let c = manager.selected {
                CanvasEditor(canvas: c).id(c.id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text(tr("Полотно — це повноекранний вихід на зовнішній монітор.", "A canvas is a fullscreen output on an external display."))
                    Text(tr("Натисни «Додати полотно», обери монітор і що на ньому показувати: своє джерело або будь-яке NDI-джерело з мережі.",
                            "Press “Add canvas”, pick a display and what to show: one of your sources or any NDI source on the network."))
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { manager.refreshScreens(); manager.startDiscovery() }
        .onDisappear { manager.stopDiscovery() }
    }
}

// MARK: - Virtual displays tab

struct VirtualDisplayTab: View {
    @EnvironmentObject var manager: VirtualDisplayManager

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(manager.displays) { d in
                        VirtualDisplayChip(display: d, selected: d.id == manager.selected?.id) { manager.selectedID = d.id }
                    }
                    Button { manager.add() } label: { Label(tr("Додати екран", "Add display"), systemImage: "plus") }
                        .disabled(!manager.supported)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            if let d = manager.selected {
                VirtualDisplayEditor(display: d).id(d.id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.dashed.badge.record").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text(tr("Віртуальний екран — додатковий монітор, якого фізично немає.", "A virtual display is an extra monitor that doesn't physically exist."))
                    Text(tr("Відкрий на ньому PowerPoint, Keynote чи PDF — і він одразу йде по NDI та Syphon у Resolume, OBS, vMix, ProPresenter чи OpenMix. Без окремих програм.",
                            "Open PowerPoint, Keynote or a PDF on it — and it goes straight over NDI and Syphon to Resolume, OBS, vMix, ProPresenter or OpenMix. No extra apps."))
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if !manager.supported {
                        Text(tr("Ця версія macOS не підтримує віртуальні екрани.", "This macOS version doesn't support virtual displays."))
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct VirtualDisplayChip: View {
    @ObservedObject var display: VirtualDisplay
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "display")
                    .foregroundStyle(display.displayID != 0 ? Color.green : Color.secondary)
                Text(display.config.name).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 3×3 map: the main display in the middle, eight spots around it.
struct PositionGrid: View {
    @Binding var selection: Int
    // grid cell (row, col) → position code (0 right, 1 left, 2 top, 3 bottom, 4 TL, 5 TR, 6 BL, 7 BR)
    private let layout: [[Int?]] = [[4, 2, 5], [1, nil, 0], [6, 3, 7]]

    var body: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<3, id: \.self) { r in
                GridRow {
                    ForEach(0..<3, id: \.self) { c in
                        if let code = layout[r][c] {
                            Button { selection = code } label: {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(selection == code ? Color.accentColor : Color.secondary.opacity(0.18))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(selection == code ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: 1))
                                    .frame(width: 38, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.secondary.opacity(0.55))
                                .overlay(Image(systemName: "menubar.dock.rectangle").font(.system(size: 11)).foregroundStyle(.white.opacity(0.9)))
                                .frame(width: 38, height: 24)
                                .help(tr("Твій основний екран", "Your main display"))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct VirtualCaptureControls: View {
    @EnvironmentObject var controller: AppController
    @ObservedObject var channel: Channel
    @ObservedObject var engine: CaptureEngine

    var body: some View {
        Toggle(tr("Syphon (програми на цьому Маці: Resolume, OBS, ProPresenter)", "Syphon (apps on this Mac: Resolume, OBS, ProPresenter)"), isOn: $channel.config.syphonEnabled)
            .onChange(of: channel.config.syphonEnabled) { _, _ in controller.restart(channel) }
        Toggle(tr("NDI (по мережі: vMix, OBS, OpenMix, інші комп'ютери)", "NDI (network: vMix, OBS, OpenMix, other computers)"), isOn: $channel.config.ndiEnabled)
            .onChange(of: channel.config.ndiEnabled) { _, _ in controller.restart(channel) }
        Toggle(tr("Показувати курсор у трансляції", "Show the mouse pointer in the stream"), isOn: $channel.config.showCursor)
        HStack(spacing: 6) {
            Circle().fill(engine.isRunning ? Color.green : Color.secondary).frame(width: 8, height: 8)
            if engine.isRunning {
                Text(String(format: tr("В ефірі · %.0f fps · %@", "Live · %.0f fps · %@"), engine.sendFPS, engine.outputSize)
                     + (channel.config.ndiEnabled ? tr(" · NDI-приймачів: \(engine.connections)", " · NDI receivers: \(engine.connections)") : "")
                     + (channel.config.syphonEnabled ? (engine.syphonClients ? tr(" · Syphon: бере", " · Syphon: in use") : tr(" · Syphon: ніхто не бере", " · Syphon: no one")) : ""))
            } else {
                Text(engine.status)
            }
        }
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

struct VirtualDisplayEditor: View {
    @EnvironmentObject var manager: VirtualDisplayManager
    @EnvironmentObject var controller: AppController
    @ObservedObject var display: VirtualDisplay

    private var resBinding: Binding<String> {
        Binding(get: { "\(display.config.width)x\(display.config.height)" },
                set: { v in
                    if let r = VDResolution.presets.first(where: { $0.id == v }) {
                        display.config.width = r.w
                        display.config.height = r.h
                    }
                })
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Toggle(tr("Екран увімкнено", "Display on"), isOn: $display.config.enabled)
                    Spacer()
                    Button(role: .destructive) { manager.remove(display) } label: { Image(systemName: "trash") }
                        .help(tr("Видалити екран", "Remove display"))
                }
                Text(display.status).font(.callout).foregroundStyle(.secondary)
            }

            Section(tr("Екран", "Display")) {
                TextField(tr("Назва (так само зветься джерело NDI / Syphon)", "Name (also the NDI / Syphon source name)"), text: $display.config.name)
                Picker(tr("Роздільність", "Resolution"), selection: resBinding) {
                    ForEach(VDResolution.presets) { Text($0.label).tag($0.id) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Picker(tr("Частота проекту", "Project frame rate"), selection: $display.config.fps) {
                        ForEach(VDConfig.projectRates, id: \.fps) { Text($0.label).tag($0.fps) }
                    }
                    .pickerStyle(.segmented)
                    Text(tr("Та сама, що в Resolume, OBS, vMix, ProPresenter чи OpenMix. Екран сам працюватиме на \(display.config.displayHz == display.config.displayHz.rounded() ? String(Int(display.config.displayHz)) : String(format: "%.2f", display.config.displayHz)) Гц — плавно для тебе й рівно в трансляції.",
                            "Same as in Resolume, OBS, vMix, ProPresenter or OpenMix. The display itself runs at \(display.config.displayHz == display.config.displayHz.rounded() ? String(Int(display.config.displayHz)) : String(format: "%.2f", display.config.displayHz)) Hz — smooth for you, even in the stream."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent(tr("Де розташувати", "Position")) {
                    PositionGrid(selection: $display.config.side)
                }
                Toggle(tr("HiDPI (Retina) — дрібніший текст, удвічі більше пікселів", "HiDPI (Retina) — sharper text, twice the pixels"), isOn: $display.config.hidpi)
            }

            Section(tr("Захоплення", "Capture")) {
                Toggle(tr("Захоплювати цей екран", "Capture this display"), isOn: $display.config.autoCapture)
                if display.config.autoCapture, let ch = controller.channel(named: display.config.name) {
                    VirtualCaptureControls(channel: ch, engine: ch.engine)
                }
                Text(tr("У своїй програмі додай джерело Syphon (на цьому Маці, без затримки) або NDI (по мережі) з назвою «\(display.config.name)».",
                        "In your app add a Syphon source (this Mac, no delay) or an NDI source (network) named “\(display.config.name)”."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Button(tr("Відкрити налаштування дисплеїв macOS", "Open macOS Displays settings")) {
                    if let u = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") { NSWorkspace.shared.open(u) }
                }
                Text(tr("Екрани працюють, поки відкрита NDI Capture (можна згорнути в рядок меню). Коли програму закрити, вікна з них повернуться на основний екран.",
                        "Displays exist while NDI Capture is open (it can live in the menu bar). When the app quits, their windows move back to the main screen."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
    }
}

struct CanvasChip: View {
    @ObservedObject var canvas: CanvasOutput
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: canvas.config.visible ? "display" : "display.trianglebadge.exclamationmark")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(canvas.config.visible ? (canvas.fps > 0 ? Color.green : Color.orange) : Color.secondary)
                Text(canvas.config.name).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct CanvasEditor: View {
    @EnvironmentObject var manager: CanvasManager
    @EnvironmentObject var controller: AppController
    @ObservedObject var canvas: CanvasOutput

    /// One picker value for the source: "none", "ch:<uuid>" or "ndi:<name>".
    private var sourceBinding: Binding<String> {
        Binding(
            get: {
                switch canvas.config.sourceType {
                case "channel": return "ch:" + (canvas.config.channelID?.uuidString ?? "")
                case "ndi": return "ndi:" + canvas.config.ndiName
                default: return "none"
                }
            },
            set: { v in
                if v.hasPrefix("ch:"), let id = UUID(uuidString: String(v.dropFirst(3))) {
                    canvas.config.channelID = id
                    canvas.config.sourceType = "channel"
                } else if v.hasPrefix("ndi:") {
                    canvas.config.ndiName = String(v.dropFirst(4))
                    canvas.config.sourceType = "ndi"
                } else {
                    canvas.config.sourceType = "none"
                }
            })
    }

    private var ndiList: [String] {
        var l = manager.ndiSources
        if canvas.config.sourceType == "ndi" && !canvas.config.ndiName.isEmpty && !l.contains(canvas.config.ndiName) {
            l.insert(canvas.config.ndiName, at: 0)
        }
        return l
    }

    private var screenIsMain: Bool {
        manager.screens.first { $0.id == canvas.config.displayUUID }?.isMain ?? false
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Toggle(tr("Показувати на моніторі", "Show on display"), isOn: $canvas.config.visible)
                    Spacer()
                    Button(role: .destructive) { manager.remove(canvas) } label: { Image(systemName: "trash") }
                        .help(tr("Видалити полотно", "Remove canvas"))
                }
                Text(canvas.status).font(.callout).foregroundStyle(.secondary)
                if canvas.config.visible && canvas.fps > 0 {
                    Text("\(Int(canvas.fps)) fps · \(canvas.frameSize)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }

            Section(tr("Полотно", "Canvas")) {
                TextField(tr("Назва", "Name"), text: $canvas.config.name)
                Picker(tr("Монітор", "Display"), selection: $canvas.config.displayUUID) {
                    if !manager.screens.contains(where: { $0.id == canvas.config.displayUUID }) {
                        Text(tr("— не підключено —", "— not connected —")).tag(canvas.config.displayUUID)
                    }
                    ForEach(manager.screens) { s in
                        Text(s.isMain ? "\(s.name) (\(s.size)) — " + tr("головний", "main") : "\(s.name) (\(s.size))").tag(s.id)
                    }
                }
                if screenIsMain {
                    Text(tr("Це головний екран: полотно закриє робочий стіл. Сховати будь-коли — ⌃⌥⌘C.",
                            "This is the main display: the canvas will cover your desktop. Hide any time with ⌃⌥⌘C."))
                        .font(.caption).foregroundStyle(.orange)
                }
                Picker(tr("Масштаб", "Scaling"), selection: $canvas.config.fit) {
                    ForEach(CanvasFit.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section(tr("Що показувати", "What to show")) {
                Picker(tr("Джерело", "Source"), selection: sourceBinding) {
                    Text(tr("— чорний екран —", "— black —")).tag("none")
                    Section(tr("Мої джерела (напряму, без мережі)", "My sources (direct, no network)")) {
                        ForEach(controller.channels) { ch in
                            Text(ch.config.name).tag("ch:" + ch.id.uuidString)
                        }
                    }
                    if !ndiList.isEmpty {
                        Section(tr("NDI у мережі", "NDI on the network")) {
                            ForEach(ndiList, id: \.self) { n in Text(n).tag("ndi:" + n) }
                        }
                    }
                }
                Text(tr("Свої джерела показуються напряму з відеопам'яті — майже без навантаження і затримки. NDI з мережі (vMix, інші комп'ютери) розпаковується: кілька відсотків CPU на потік 1080p.",
                        "Your own sources are shown straight from video memory — almost no load or latency. Network NDI (vMix, other computers) is decoded: a few percent CPU per 1080p stream."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
    }
}

struct CropRow: View {
    let title: String
    @Binding var value: Double
    var body: some View {
        HStack {
            Text(title).frame(width: 130, alignment: .leading)
            Slider(value: $value, in: 0...45, step: 1)
            Text("\(Int(value))%").monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}

// MARK: - Audio tab

struct AudioTab: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var catalog: SourceCatalog
    @EnvironmentObject var mixer: AudioMixer
    @AppStorage(K.audioEnabled) private var audioEnabled = false

    var body: some View {
        Form {
            Section {
                Toggle(tr("Передавати звук в NDI", "Send audio over NDI"), isOn: $audioEnabled)
                Picker(tr("Звук іде разом із джерелом", "Send audio with source"), selection: Binding(
                    get: { controller.audioChannel?.id },
                    set: { id in if let ch = controller.channels.first(where: { $0.id == id }) { controller.setAudioChannel(ch) } }
                )) {
                    ForEach(controller.channels) { ch in Text(ch.config.name).tag(Optional(ch.id)) }
                }
                if let a = controller.audioChannel, !a.config.ndiEnabled {
                    Text(tr("У джерела «\(a.config.name)» вимкнено NDI — звук іде лише через NDI.", "Source “\(a.config.name)” has NDI off — audio is sent over NDI only."))
                        .font(.caption).foregroundStyle(.orange)
                }
                Picker(tr("Джерело звуку", "Audio source"), selection: $mixer.mode) {
                    ForEach(AudioMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section(tr("Загальна гучність", "Master volume")) {
                MixerStrip(name: tr("Майстер", "Master"), icon: NSImage(systemSymbolName: "speaker.wave.3.fill", accessibilityDescription: nil),
                           volume: $mixer.masterVolume, muted: $mixer.masterMuted, level: mixer.masterLevel)
            }

            if mixer.mode == .apps {
                Section {
                    if mixer.apps.isEmpty {
                        Text(tr("Немає запущених програм. Натисни «Оновити».", "No apps running. Press “Refresh”.")).foregroundStyle(.secondary)
                    }
                    ForEach(mixer.apps) { AppStripRow(source: $0) }
                } header: {
                    HStack {
                        Text(tr("Програми — познач, які чути", "Apps — tick the ones to hear"))
                        Spacer()
                        Button(tr("Оновити", "Refresh")) { catalog.refresh() }.buttonStyle(.borderless)
                    }
                } footer: {
                    Text(tr("У кожної програми своя гучність: натисни «⋯» — відкриється вертикальний фейдер. За замовчуванням 100%.", "Each app has its own volume: press “⋯” to open a vertical fader. Default is 100%."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text(tr("Захоплюється весь звук системи (крім самого NDI Capture). Гучність — майстер-фейдером вище.", "All system audio is captured (except NDI Capture itself). Use the master fader above for volume."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
        .onChange(of: audioEnabled) { _, _ in controller.applyAudioEnabled() }
    }
}

struct AppStripRow: View {
    @ObservedObject var source: AudioSource
    var body: some View {
        MixerStrip(name: source.name,
                   icon: NSRunningApplication(processIdentifier: source.pid)?.icon,
                   volume: $source.volume, muted: $source.muted, level: source.level,
                   enabled: $source.enabled)
    }
}

struct MixerStrip: View {
    let name: String
    let icon: NSImage?
    @Binding var volume: Double
    @Binding var muted: Bool
    let level: Float
    var enabled: Binding<Bool>? = nil
    @State private var showFader = false

    var body: some View {
        HStack(spacing: 10) {
            if let enabled {
                Toggle("", isOn: enabled).labelsHidden().toggleStyle(.checkbox)
            }
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 20, height: 20)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(name).lineLimit(1)
                LevelMeter(level: muted ? 0 : level).frame(height: 5)
            }
            Spacer(minLength: 8)
            Text("\(Int((volume * 100).rounded()))%")
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(muted ? .secondary : .primary)
            Button { muted.toggle() } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(muted ? Color.red : Color.primary)
                    .frame(width: 20)
            }
            .buttonStyle(.borderless)
            .help(muted ? tr("Увімкнути звук", "Unmute audio") : tr("Вимкнути звук", "Mute audio"))
            Button { showFader.toggle() } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15))
            }
            .buttonStyle(.borderless)
            .help(tr("Гучність", "Volume"))
            .popover(isPresented: $showFader, arrowEdge: .trailing) {
                FaderPopover(name: name, volume: $volume, muted: $muted)
            }
        }
        .opacity(enabled?.wrappedValue == false ? 0.45 : 1)
    }
}

struct FaderPopover: View {
    let name: String
    @Binding var volume: Double
    @Binding var muted: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(name).font(.headline).lineLimit(1)
            Text("\(Int((volume * 100).rounded()))%").font(.title3.monospacedDigit())
            VerticalFader(value: $volume).frame(width: 46, height: 200)
            HStack(spacing: 6) {
                Button("0%") { volume = 0 }
                Button("50%") { volume = 0.5 }
                Button("100%") { volume = 1 }
            }
            .controlSize(.small)
            Toggle(tr("Без звуку", "Muted"), isOn: $muted).toggleStyle(.checkbox)
        }
        .padding(14)
        .frame(width: 170)
    }
}

/// Mixer-style vertical fader (drag or scroll).
struct VerticalFader: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let thumbH: CGFloat = 16
            let travel = h - thumbH
            let y = travel * (1 - value)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.secondary.opacity(0.25))
                    .frame(width: 6)
                    .frame(maxWidth: .infinity)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor)
                    .frame(width: 6, height: max(0, h - y - thumbH / 2))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { t in
                    Rectangle().fill(Color.secondary.opacity(0.5))
                        .frame(width: 14, height: 1)
                        .offset(x: -16, y: travel * (1 - t) + thumbH / 2)
                }
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(nsColor: .controlColor))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.6)))
                    .overlay(Rectangle().fill(Color.primary.opacity(0.6)).frame(height: 1.5).padding(.horizontal, 5))
                    .shadow(radius: 1, y: 1)
                    .frame(width: 34, height: thumbH)
                    .offset(y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let pos = min(max(v.location.y - thumbH / 2, 0), travel)
                value = Double(1 - pos / max(travel, 1))
            })
        }
    }
}

struct LevelMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { g in
            // Perceptual scale: show roughly -60..0 dB.
            let db = 20 * log10(max(Double(level), 0.000_001))
            let frac = max(0, min(1, (db + 60) / 60))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule()
                    .fill(LinearGradient(colors: [.green, .green, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                    .frame(width: g.size.width)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: g.size.width * frac)
                    }
            }
        }
    }
}

// MARK: - Integrations tab

struct IntegrationsTab: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var obs: OBSClient

    @AppStorage(K.oscInEnabled) private var oscInEnabled = false
    @AppStorage(K.oscInPort) private var oscInPort = 9000
    @AppStorage(K.resolumeEnabled) private var resolumeEnabled = false
    @AppStorage(K.resolumeHost) private var resolumeHost = "127.0.0.1"
    @AppStorage(K.resolumePort) private var resolumePort = 7000
    @AppStorage(K.resolumeStartAddr) private var resStartAddr = "/composition/columns/1/connect"
    @AppStorage(K.resolumeStartValue) private var resStartValue = "1"
    @AppStorage(K.resolumeStopAddr) private var resStopAddr = ""
    @AppStorage(K.resolumeStopValue) private var resStopValue = "1"
    @AppStorage(K.vmixEnabled) private var vmixEnabled = false
    @AppStorage(K.vmixHost) private var vmixHost = "192.168.1.100"
    @AppStorage(K.vmixPort) private var vmixPort = 8088
    @AppStorage(K.vmixAutoAdd) private var vmixAutoAdd = true
    @AppStorage(K.obsEnabled) private var obsEnabled = false
    @AppStorage(K.obsHost) private var obsHost = "127.0.0.1"
    @AppStorage(K.obsPort) private var obsPort = 4455
    @AppStorage(K.obsPassword) private var obsPassword = ""
    @AppStorage(K.obsSceneStart) private var obsSceneStart = ""
    @AppStorage(K.obsSceneStop) private var obsSceneStop = ""
    @AppStorage(K.hotkeysEnabled) private var hotkeysEnabled = true

    var body: some View {
        Form {
            if !controller.integrationLog.isEmpty {
                Section { Text(controller.integrationLog).font(.callout) }
            }

            Section("Resolume Arena") {
                Toggle(tr("Надсилати OSC у Resolume під час старту/стопу", "Send OSC to Resolume on start/stop"), isOn: $resolumeEnabled)
                HStack {
                    TextField(tr("Адреса", "Host"), text: $resolumeHost)
                    InlineLabel(tr("Порт", "Port")) { TextField("", value: $resolumePort, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 64) }
                }
                HStack {
                    TextField(tr("Під час старту: OSC-адреса", "On start: OSC address"), text: $resStartAddr)
                    InlineLabel(tr("Значення", "Value")) { TextField("", text: $resStartValue).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 44) }
                    Button(tr("Тест", "Test")) { controller.sendResolume(addrKey: K.resolumeStartAddr, valueKey: K.resolumeStartValue) }
                }
                HStack {
                    TextField(tr("Під час стопу: OSC-адреса (необов'язково)", "On stop: OSC address (optional)"), text: $resStopAddr)
                    InlineLabel(tr("Значення", "Value")) { TextField("", text: $resStopValue).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 44) }
                    Button(tr("Тест", "Test")) { controller.sendResolume(addrKey: K.resolumeStopAddr, valueKey: K.resolumeStopValue) }
                }
                Text(tr("У Resolume: Preferences → OSC → увімкни OSC Input (порт 7000). Адреса будь-якої кнопки/кліпу — правий клік → Edit OSC. Відео в Resolume: Sources → Syphon (цей Мак) або NDI (по мережі).", "In Resolume: Preferences → OSC → enable OSC Input (port 7000). Any button/clip address: right-click → Edit OSC. Video in Resolume: Sources → Syphon (this Mac) or NDI (network)."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("vMix") {
                Toggle(tr("Зв'язок із vMix", "Connect to vMix"), isOn: $vmixEnabled)
                HStack {
                    TextField(tr("IP комп'ютера з vMix", "vMix computer IP"), text: $vmixHost)
                    InlineLabel(tr("Порт", "Port")) { TextField("", value: $vmixPort, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 64) }
                }
                Toggle(tr("Автоматично додавати NDI-входи у vMix під час старту", "Automatically add NDI inputs to vMix on start"), isOn: $vmixAutoAdd)
                HStack {
                    Button(tr("Додати входи зараз", "Add inputs now")) { controller.vmixAddAll() }
                    Spacer()
                    Button("Cut") { controller.vmixFunction("Cut", title: "Cut") }
                    Button("Fade") { controller.vmixFunction("Fade", title: "Fade") }
                    Button(tr("Запис", "Record")) { controller.vmixFunction("StartStopRecording", title: tr("Запис", "Record")) }
                    Button(tr("Стрім", "Stream")) { controller.vmixFunction("StartStopStreaming", title: tr("Стрім", "Stream")) }
                }
                .disabled(!vmixEnabled)
                Text(tr("Tally (PROGRAM/PREVIEW) приходить із vMix через NDI автоматично. У vMix: Settings → Web Controller має бути увімкнено (порт 8088).", "Tally (PROGRAM/PREVIEW) comes from vMix over NDI automatically. In vMix: Settings → Web Controller must be enabled (port 8088)."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("OBS") {
                Toggle(tr("Зв'язок з OBS (obs-websocket)", "Connect to OBS (obs-websocket)"), isOn: $obsEnabled)
                HStack {
                    TextField(tr("Адреса", "Host"), text: $obsHost)
                    InlineLabel(tr("Порт", "Port")) { TextField("", value: $obsPort, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 64) }
                }
                SecureField(tr("Пароль WebSocket", "WebSocket password"), text: $obsPassword)
                HStack {
                    Button(obs.connected ? tr("Перепідключити", "Reconnect") : tr("Підключити", "Connect")) { controller.applyOBS() }
                        .disabled(!obsEnabled)
                    Text(obs.state).font(.caption).foregroundStyle(.secondary)
                }
                Picker(tr("Сцена під час старту", "Scene on start"), selection: $obsSceneStart) {
                    Text(tr("— не змінювати —", "— don't change —")).tag("")
                    ForEach(sceneList(including: obsSceneStart), id: \.self) { Text($0).tag($0) }
                }
                Picker(tr("Сцена під час стопу", "Scene on stop"), selection: $obsSceneStop) {
                    Text(tr("— не змінювати —", "— don't change —")).tag("")
                    ForEach(sceneList(including: obsSceneStop), id: \.self) { Text($0).tag($0) }
                }
                Text(tr("В OBS: Інструменти → Налаштування сервера WebSocket → увімкнути. Відео в OBS: джерело NDI (плагін DistroAV) або Syphon.", "In OBS: Tools → WebSocket Server Settings → enable. Video in OBS: NDI source (DistroAV plugin) or Syphon."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(tr("Керування через OSC (вхідне)", "OSC control (incoming)")) {
                Toggle(tr("Приймати OSC-команди", "Accept OSC commands"), isOn: $oscInEnabled)
                HStack {
                    Text(tr("UDP-порт", "UDP port"))
                    Spacer()
                    TextField("", value: $oscInPort, format: .number.grouping(.never)).frame(width: 80)
                }
                Text(controller.oscState).font(.caption).foregroundStyle(.secondary)
                DisclosureGroup(tr("Список команд", "Command list")) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("/ndicapture/start · /stop · /toggle   (усі джерела)", "/ndicapture/start · /stop · /toggle   (all sources)"))
                        Text(tr("/ndicapture/2/start · /2/stop · /2/toggle   (джерело №2)", "/ndicapture/2/start · /2/stop · /2/toggle   (source #2)"))
                        Text("/ndicapture/fps 60   ·   /ndicapture/2/fps 30   ·   /ndicapture/fps/60 (Resolume)")
                        Text(tr("/ndicapture/volume 0.8   (майстер, 0–1 або 0–100)", "/ndicapture/volume 0.8   (master, 0–1 or 0–100)"))
                        Text(tr("/ndicapture/canvas/1/source \"Mac Capture 2\"   (що показувати на полотні 1)", "/ndicapture/canvas/1/source \"Mac Capture 2\"   (what canvas 1 shows)"))
                        Text(tr("/ndicapture/canvas/1/show 1 | 0   ·   /ndicapture/canvas/hide", "/ndicapture/canvas/1/show 1 | 0   ·   /ndicapture/canvas/hide"))
                        Text(tr("/ndicapture/canvas/1/source/2   (Resolume: полотно 1 ← моє джерело №2, /source/0 — чорний)", "/ndicapture/canvas/1/source/2   (Resolume: canvas 1 ← my source #2, /source/0 — black)"))
                        Text("/ndicapture/mute 1 | 0")
                        Text("/ndicapture/app/volume \"Spotify\" 0.5")
                        Text(tr("/ndicapture/2/source \"Екран 2\"   (лише коли джерело зупинене)", "/ndicapture/2/source \"Display 2\"   (only while the source is stopped)"))
                    }
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                }
                Text(tr("Підходить для Resolume (Shortcuts → OSC Output), TouchOSC, Bitfocus Companion / Stream Deck.", "Works with Resolume (Shortcuts → OSC Output), TouchOSC, Bitfocus Companion / Stream Deck."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(tr("Гарячі клавіші", "Hotkeys")) {
                Toggle(tr("Глобальні гарячі клавіші", "Global hotkeys"), isOn: $hotkeysEnabled)
                Text(tr("⌃⌥⌘S — запустити/зупинити всі джерела   ·   ⌃⌥⌘M — звук увімк/вимк   ·   ⌃⌥⌘C — сховати всі полотна (працює завжди)", "⌃⌥⌘S — start/stop all sources   ·   ⌃⌥⌘M — audio on/off   ·   ⌃⌥⌘C — hide all canvases (always works)")).font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
        .onChange(of: oscInEnabled) { _, _ in controller.applyOSCServer() }
        .onChange(of: oscInPort) { _, _ in controller.applyOSCServer() }
        .onChange(of: obsEnabled) { _, _ in controller.applyOBS() }
        .onChange(of: hotkeysEnabled) { _, _ in controller.applyHotkeys() }
    }

    /// Scene list from OBS, keeping a saved scene visible even when OBS is offline.
    private func sceneList(including saved: String) -> [String] {
        var list = obs.scenes
        if !saved.isEmpty && !list.contains(saved) { list.insert(saved, at: 0) }
        return list
    }
}


/// Small "Label [field]" pair that never wraps its label (used for Port / Value next to a wide field).
struct InlineLabel<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    init(_ label: String, @ViewBuilder content: @escaping () -> Content) { self.label = label; self.content = content }
    var body: some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            content()
        }
        .fixedSize()
    }
}
