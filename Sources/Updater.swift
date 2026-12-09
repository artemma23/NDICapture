import AppKit
import Foundation
import SwiftUI

/// Checks GitHub Releases of this repo, downloads the new zip, replaces the app and relaunches it.
final class Updater: ObservableObject {
    static let repo = "artemma23/NDICapture"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, notes: String, zip: URL?, page: URL)
        case downloading(Double)
        case installing
        case failed(String)
    }

    @Published var state: State = .idle
    @Published var showPanel = false

    private var progressObservation: NSKeyValueObservation?
    private let lastCheckKey = "updater.lastCheck"

    var availableVersion: String? {
        if case .available(let v, _, _, _) = state { return v }
        return nil
    }

    // MARK: Check

    private var autoTimer: Timer?

    /// Called at launch: checks right away (quietly), then every hour while the app is open.
    /// Only shows a badge if something is new.
    func checkInBackgroundIfDue() {
        quietCheck(minInterval: 60)
        if autoTimer == nil {
            autoTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                self?.quietCheck(minInterval: 600)
            }
        }
    }

    private func quietCheck(minInterval: TimeInterval) {
        if availableVersion != nil { return }
        if case .checking = state { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        guard Date().timeIntervalSince1970 - last > minInterval else { return }
        check(userInitiated: false)
    }

    func check(userInitiated: Bool) {
        if case .downloading = state { return }
        if case .installing = state { return }
        state = .checking
        if userInitiated { showPanel = true }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("NDICapture/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            DispatchQueue.main.async { self?.handleCheck(data: data, response: resp, error: error, userInitiated: userInitiated) }
        }.resume()
    }

    private func handleCheck(data: Data?, response: URLResponse?, error: Error?, userInitiated: Bool) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
        guard error == nil, let data,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String else {
            state = userInitiated
                ? .failed(tr("Не вдалося перевірити оновлення. Перевір інтернет.", "Could not check for updates. Check your internet connection."))
                : .idle
            return
        }
        let remote = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        guard Self.isNewer(remote, than: AppInfo.version) else {
            state = .upToDate
            return
        }
        let notes = obj["body"] as? String ?? ""
        let page = (obj["html_url"] as? String).flatMap(URL.init(string:)) ?? Self.releasesPage
        let assets = obj["assets"] as? [[String: Any]] ?? []
        // A release can hold both the Mac and the Windows archive — take the Mac one.
        let zips = assets.filter { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
        let macZip = zips.first { !(($0["name"] as? String)?.lowercased().contains("win") ?? false) }
        let zip = macZip.flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
        state = .available(version: remote, notes: notes, zip: zip, page: page)
    }

    /// "2.10" > "2.9", "2.3.1" > "2.3".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Download & install

    func installUpdate() {
        guard case .available(let version, _, let zipURL, let page) = state else { return }
        guard let zipURL else { NSWorkspace.shared.open(page); return }

        let appURL = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: appURL.deletingLastPathComponent().path) else {
            state = .failed(tr("Немає прав замінити програму в цій папці — завантаж оновлення вручну.",
                               "No permission to replace the app in this folder — download the update manually."))
            NSWorkspace.shared.open(page)
            return
        }

        state = .downloading(0)
        let task = URLSession.shared.downloadTask(with: zipURL) { [weak self] tmpZip, _, error in
            guard let self else { return }
            guard let tmpZip, error == nil else {
                DispatchQueue.main.async { self.state = .failed(tr("Не вдалося завантажити оновлення.", "Download failed.")) }
                return
            }
            // The temp file is deleted when this handler returns — move it out first.
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("ndicapture-update-\(UUID().uuidString)")
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let zip = work.appendingPathComponent("update.zip")
                try FileManager.default.moveItem(at: tmpZip, to: zip)
                DispatchQueue.main.async { self.state = .installing }
                try self.unpackAndRelaunch(zip: zip, work: work, expectedVersion: version, target: appURL)
            } catch {
                DispatchQueue.main.async {
                    self.state = .failed(tr("Не вдалося встановити оновлення: \(error.localizedDescription)",
                                            "Could not install the update: \(error.localizedDescription)"))
                }
            }
        }
        progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                if case .downloading = self?.state { self?.state = .downloading(p.fractionCompleted) }
            }
        }
        task.resume()
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
    }

    private func unpackAndRelaunch(zip: URL, work: URL, expectedVersion: String, target: URL) throws {
        let out = work.appendingPathComponent("unpacked")
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])

        // Find "NDI Capture.app" inside the archive (it sits one folder deep).
        let fm = FileManager.default
        var newApp: URL?
        if let en = fm.enumerator(at: out, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in en where url.pathExtension == "app" {
                newApp = url
                break
            }
        }
        guard let newApp, let info = Bundle(url: newApp)?.infoDictionary else {
            throw UpdateError(errorDescription: tr("в архіві немає програми", "no app in the archive"))
        }
        // Safety: only install our own app, and only a newer version.
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
            throw UpdateError(errorDescription: tr("архів містить іншу програму", "the archive contains a different app"))
        }
        let newVersion = info["CFBundleShortVersionString"] as? String ?? "0"
        guard Self.isNewer(newVersion, than: AppInfo.version) else {
            throw UpdateError(errorDescription: tr("в архіві не новіша версія", "the archive is not newer"))
        }

        // A small script waits until this app quits, swaps the bundle and opens the new one.
        let script = work.appendingPathComponent("install.sh")
        try """
        #!/bin/bash
        PID="$1"; NEW="$2"; TARGET="$3"; WORK="$4"
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        rm -rf "$TARGET"
        /usr/bin/ditto "$NEW" "$TARGET"
        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null
        /usr/bin/open "$TARGET"
        rm -rf "$WORK"
        """.write(to: script, atomically: true, encoding: .utf8)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, "\(ProcessInfo.processInfo.processIdentifier)", newApp.path, target.path, work.path]
        try p.run()

        DispatchQueue.main.async {
            AppController.shared?.stopAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.terminate(nil) }
        }
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw UpdateError(errorDescription: "\(tool) exit \(p.terminationStatus)")
        }
        return p.terminationStatus
    }
}

// MARK: - UI

/// Version tag in the header; click → check for updates. Shows a green "update" badge when one is found.
struct UpdateButton: View {
    @ObservedObject var updater: Updater

    var body: some View {
        Button { updater.showPanel = true; if updater.availableVersion == nil { updater.check(userInitiated: true) } } label: {
            HStack(spacing: 6) {
                VersionTag()
                if let v = updater.availableVersion {
                    Text("⬆︎ v\(v)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.green))
                }
            }
        }
        .buttonStyle(.plain)
        .help(tr("Перевірити оновлення", "Check for updates"))
        .popover(isPresented: $updater.showPanel, arrowEdge: .bottom) {
            UpdatePanel(updater: updater).frame(width: 360)
        }
    }
}

struct UpdatePanel: View {
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Оновлення", "Updates")).font(.headline)
            Text(tr("Встановлено: v\(AppInfo.version) · збірка \(AppInfo.build)",
                    "Installed: v\(AppInfo.version) · build \(AppInfo.build)"))
                .font(.caption).foregroundStyle(.secondary)

            switch updater.state {
            case .idle, .checking:
                HStack { ProgressView().controlSize(.small); Text(tr("Перевіряю…", "Checking…")) }
            case .upToDate:
                Label(tr("У тебе остання версія 👍", "You have the latest version 👍"), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Button(tr("Перевірити ще раз", "Check again")) { updater.check(userInitiated: true) }
            case .available(let v, let notes, _, let page):
                Label(tr("Доступна нова версія v\(v)", "New version v\(v) is available"), systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.green).font(.callout.weight(.semibold))
                if !notes.isEmpty {
                    ScrollView {
                        Text(notes).font(.caption).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    .frame(maxHeight: 180)
                }
                HStack {
                    Button(tr("Оновити зараз", "Update now")) { updater.installUpdate() }
                        .keyboardShortcut(.defaultAction)
                    Button(tr("Сторінка релізу", "Release page")) { NSWorkspace.shared.open(page) }
                    Spacer()
                    Button(tr("Пізніше", "Later")) { updater.showPanel = false }
                }
                Text(tr("Програма закриється, оновиться й відкриється сама. Після оновлення macOS може знову попросити дозвіл «Запис екрана».",
                        "The app will quit, update and reopen itself. After updating macOS may ask for Screen Recording permission again."))
                    .font(.caption2).foregroundStyle(.secondary)
            case .downloading(let p):
                Text(tr("Завантажую…", "Downloading…"))
                ProgressView(value: p)
            case .installing:
                HStack { ProgressView().controlSize(.small); Text(tr("Встановлюю, програма зараз перезапуститься…", "Installing, the app will restart…")) }
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                HStack {
                    Button(tr("Спробувати ще раз", "Try again")) { updater.check(userInitiated: true) }
                    Button(tr("Відкрити сторінку релізу", "Open release page")) { NSWorkspace.shared.open(Updater.releasesPage) }
                }
            }
        }
        .padding(14)
    }
}
