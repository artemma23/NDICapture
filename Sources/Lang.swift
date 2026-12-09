import SwiftUI

/// Interface language: Ukrainian or English.
enum AppLang: String {
    case uk, en
    var badge: String { self == .uk ? "UK" : "EN" }
}

final class LangStore: ObservableObject {
    static let shared = LangStore()
    /// Read by `tr(_:_:)` from anywhere (UI, engine status texts).
    static var current: AppLang = AppLang(rawValue: UserDefaults.standard.string(forKey: "appLang") ?? "") ?? .uk

    @Published var lang: AppLang = LangStore.current {
        didSet {
            LangStore.current = lang
            UserDefaults.standard.set(lang.rawValue, forKey: "appLang")
        }
    }

    func toggle() { lang = (lang == .uk) ? .en : .uk }
}

/// Picks the string for the current interface language.
func tr(_ uk: String, _ en: String) -> String {
    LangStore.current == .en ? en : uk
}

/// Small "UK / EN" switch styled like the macOS input-source indicator in the menu bar.
struct LangButton: View {
    @ObservedObject var store = LangStore.shared

    var body: some View {
        Button { store.toggle() } label: {
            Text(store.lang.badge)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .frame(width: 26, height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.85)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(store.lang == .uk ? "Switch interface to English" : "Перемкнути інтерфейс на українську")
    }
}
