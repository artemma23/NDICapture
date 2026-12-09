import Darwin
import Foundation
import SwiftUI
import SystemConfiguration

/// Passive network indicator: reads the interface byte counters macOS already keeps (no test traffic).
/// Every 2 s: link speed, real outgoing/incoming traffic, how full the link is.
final class NetworkMonitor: ObservableObject {
    enum Level { case good, warn, bad, none }

    @Published private(set) var level: Level = .none
    @Published private(set) var interfaceName = ""      // e.g. "USB 10/100/1000 LAN"
    @Published private(set) var bsdName = ""            // e.g. "en9"
    @Published private(set) var isWiFi = false
    @Published private(set) var linkBps: Double = 0     // negotiated link speed
    @Published private(set) var outBps: Double = 0      // measured
    @Published private(set) var inBps: Double = 0
    @Published private(set) var note = ""

    /// Set by the controller: is any NDI source live (warnings matter only then).
    var ndiLive: () -> Bool = { false }

    private var timer: Timer?
    private var last: [String: (o: UInt32, i: UInt32)] = [:]
    private var lastTime = Date()
    private var names: [String: (name: String, wifi: Bool)] = [:]

    init() {
        loadInterfaceNames()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sample() }
    }

    var utilization: Double { linkBps > 0 ? outBps / linkBps : 0 }

    // MARK: Sampling

    private struct Counters { var out: UInt32; var inp: UInt32; var baud: UInt32; var up: Bool }

    private func readCounters() -> [String: Counters] {
        var result: [String: Counters] = [:]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return result }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = p {
            defer { p = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let raw = ifa.pointee.ifa_data else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }          // physical Ethernet / Wi‑Fi only
            let d = raw.assumingMemoryBound(to: if_data.self).pointee
            let flags = Int32(ifa.pointee.ifa_flags)
            let up = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            result[name] = Counters(out: d.ifi_obytes, inp: d.ifi_ibytes, baud: d.ifi_baudrate, up: up)
        }
        return result
    }

    private func sample() {
        let now = Date()
        let dt = max(0.5, now.timeIntervalSince(lastTime))
        lastTime = now
        let cur = readCounters()

        // The busiest interface is the one carrying NDI; if idle, prefer a live wired link.
        var best: (name: String, out: Double, inp: Double, c: Counters)?
        for (name, c) in cur where c.up {
            var o = 0.0, i = 0.0
            if let prev = last[name] {
                o = Double(c.out &- prev.o) * 8 / dt      // &- handles 32-bit counter wrap
                i = Double(c.inp &- prev.i) * 8 / dt
            }
            let score = o + i
            let wifi = names[name]?.wifi ?? false
            if let b = best {
                let bScore = b.out + b.inp
                if score > bScore + 1_000 || (abs(score - bScore) <= 1_000 && !wifi && (names[b.name]?.wifi ?? false)) {
                    best = (name, o, i, c)
                }
            } else {
                best = (name, o, i, c)
            }
        }
        last = cur.mapValues { ($0.out, $0.inp) }

        guard let b = best else {
            level = .none
            interfaceName = ""
            bsdName = ""
            linkBps = 0; outBps = 0; inBps = 0
            note = tr("Немає активного мережевого підключення", "No active network connection")
            return
        }
        if names[b.name] == nil { loadInterfaceNames() }
        bsdName = b.name
        interfaceName = names[b.name]?.name ?? b.name
        isWiFi = names[b.name]?.wifi ?? false
        linkBps = Double(b.c.baud)
        outBps = b.out
        inBps = b.inp
        evaluate()
    }

    private func evaluate() {
        let live = ndiLive()
        let u = utilization
        if linkBps > 0 && u > 0.85 {
            level = .bad
            note = tr("Канал майже забитий — потік може зависати. Зменш роздільність/FPS або увімкни економний режим.",
                      "Link is nearly full — the stream may freeze. Lower resolution/FPS or enable saver mode.")
        } else if linkBps > 0 && u > 0.6 {
            level = .warn
            note = tr("Канал завантажений більше ніж на 60% — запасу мало.", "Link is over 60% busy — little headroom.")
        } else if linkBps > 0 && linkBps < 900_000_000 && !isWiFi {
            level = .warn
            note = tr("Підключення лише \(Self.format(linkBps)) — для NDI потрібен гігабіт. Перевір кабель, порт роутера й перехідник.",
                      "Link is only \(Self.format(linkBps)) — NDI needs gigabit. Check the cable, router port and adapter.")
        } else if isWiFi && live {
            level = .warn
            note = tr("Потік іде через Wi‑Fi — можливі ривки. Краще кабель.", "Streaming over Wi‑Fi — expect hiccups. Use a cable.")
        } else {
            level = .good
            note = tr("Мережа в нормі.", "Network is fine.")
        }
    }

    // MARK: Interface names (for "USB 10/100/1000 LAN" / Wi‑Fi detection)

    private func loadInterfaceNames() {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return }
        var map: [String: (String, Bool)] = [:]
        for itf in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(itf) as String? else { continue }
            let display = (SCNetworkInterfaceGetLocalizedDisplayName(itf) as String?) ?? bsd
            let type = SCNetworkInterfaceGetInterfaceType(itf) as String?
            map[bsd] = (display, type == (kSCNetworkInterfaceTypeIEEE80211 as String))
        }
        names = map.mapValues { (name: $0.0, wifi: $0.1) }
    }

    static func format(_ bps: Double) -> String {
        if bps >= 1_000_000_000 { return String(format: tr("%.1f Гбіт/с", "%.1f Gbit/s"), bps / 1_000_000_000) }
        if bps >= 1_000_000 { return String(format: tr("%.0f Мбіт/с", "%.0f Mbit/s"), bps / 1_000_000) }
        if bps >= 1_000 { return String(format: tr("%.0f Кбіт/с", "%.0f Kbit/s"), bps / 1_000) }
        return tr("0 Мбіт/с", "0 Mbit/s")
    }
}

// MARK: - Header light

struct NetworkLight: View {
    @ObservedObject var monitor: NetworkMonitor
    @State private var showDetails = false

    private var color: Color {
        switch monitor.level {
        case .good: return .green
        case .warn: return .yellow
        case .bad: return .red
        case .none: return .gray
        }
    }

    private var summary: String {
        guard monitor.level != .none else { return monitor.note }
        var lines = ["\(monitor.interfaceName) (\(monitor.bsdName))"]
        lines.append(tr("Швидкість підключення: ", "Link speed: ") +
                     (monitor.linkBps > 0 ? NetworkMonitor.format(monitor.linkBps) : tr("невідомо", "unknown")))
        lines.append(tr("Відправляється зараз: ", "Sending now: ") + NetworkMonitor.format(monitor.outBps))
        lines.append(tr("Приймається зараз: ", "Receiving now: ") + NetworkMonitor.format(monitor.inBps))
        if monitor.linkBps > 0 {
            lines.append(tr("Завантаження каналу: ", "Link usage: ") + "\(Int((monitor.utilization * 100).rounded()))%")
        }
        lines.append(monitor.note)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button { showDetails.toggle() } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                    .shadow(color: color.opacity(0.7), radius: 3)
                Text(monitor.level == .none ? tr("Мережа", "Network") : NetworkMonitor.format(monitor.outBps))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(summary)
        .popover(isPresented: $showDetails, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Circle().fill(color).frame(width: 10, height: 10)
                    Text(tr("Мережа", "Network")).font(.headline)
                }
                Text(summary).font(.callout).textSelection(.enabled)
                Text(tr("Оновлюється кожні 2 с. Програма лише читає лічильники мережевої карти — тестовий трафік не надсилається, потоку це не заважає.",
                        "Updates every 2 s. The app only reads the network card's counters — no test traffic is sent, the stream is not affected."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(width: 320)
        }
    }
}
