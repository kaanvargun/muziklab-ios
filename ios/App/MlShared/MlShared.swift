// Uygulama ile ana ekran widget'ı (MlWidget) arasında ortak: çalan şarkı durumu + kapak küçük görseli ve widget düğmeleri.
// Paylaşım ORTAK ANAHTARLIK grubuyla (keychain-access-groups "<takım>.net.vargun.muziklab.paylas"): App Group yerine
// (App Store Connect API'de App Group ucu yok, GET /v1/appGroups -> 404; Xcode'un kaydı denenmedi), anahtarlık grubu ise takımın her profilinde
// ("<takım>.*") hazır; portal kaydı gerekmez. Bu dosya HEM uygulama HEM widget hedefinde derlenir.
import Foundation
import Security
#if canImport(AppIntents)
import AppIntents
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

struct MlNowState: Codable, Equatable {
    var title: String = ""
    var artist: String = ""
    var playing: Bool = false
    var color: String = ""      // kapağın ortalama rengi (#rrggbb), widget zemini
    var stale: Bool = false     // uygulama düğmeye yanıt vermedi (kapalı): widget düğmeleri "uygulamayı aç"a döner
    var updated: Double = 0     // uygulamanın son yazdığı an (Date().timeIntervalSince1970)
}

enum MlShared {
    static let service = "net.vargun.muziklab.widget"
    static let kind = "MlNowPlaying"
    static let actionNote = Notification.Name("MlWidgetAction")
    // uygulama içinde eklenti yüklenmeden gelen widget eylemi (soğuk başlangıç): MlIosPlugin.load() alır
    static var pendingAction: String?
    static var pluginAlive = false

    private static var prefix: String? {
        guard let p = Bundle.main.object(forInfoDictionaryKey: "MlTeamPrefix") as? String, !p.isEmpty, !p.hasPrefix("$") else { return nil }
        return p
    }
    // Sıra: Xcode imzası (açık grup "<takım>.net.vargun.muziklab.paylas") → zsign imzası (profildeki "<takım>.*" yetkisi birebir
    // grup adı olarak) → grupsuz (imzasız simülatör). İlk başaranı kullan; uygulama ve widget aynı imzayla geldiği için aynısını seçer.
    private static var groups: [String?] {
        guard let p = prefix else { return [nil] }
        return [p + "net.vargun.muziklab.paylas", p + "*", nil]
    }

    private static func query(_ account: String, group g: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if let g = g { q[kSecAttrAccessGroup as String] = g }
        return q
    }

    static func write(_ account: String, _ data: Data) {
        // grup yetkisi yoksa (imzasız simülatör derlemesi: errSecMissingEntitlement) grupsuz yaz: uygulama yine çalışır
        for g in groups {
            let q = query(account, group: g)
            let attrs: [String: Any] = [kSecValueData as String: data,
                                        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
            var st = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
            if st == errSecItemNotFound {
                var add = q; attrs.forEach { add[$0.key] = $0.value }
                st = SecItemAdd(add as CFDictionary, nil)
            }
            if st == errSecSuccess || g == nil { return }
        }
    }

    static func read(_ account: String) -> Data? {
        for g in groups {
            var q = query(account, group: g)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return d }
        }
        return nil
    }

    static func state() -> MlNowState {
        guard let d = read("durum"), let s = try? JSONDecoder().decode(MlNowState.self, from: d) else { return MlNowState() }
        return s
    }
    static func save(_ s: MlNowState) { if let d = try? JSONEncoder().encode(s) { write("durum", d) } }
    static func art() -> Data? { read("kapak") }
    static func saveArt(_ d: Data) { write("kapak", d) }

    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
        #endif
    }

    // Widget düğmesi (uygulama sürecinde çalışır): JS'e ilet, uygulama 2,5 sn içinde durumu yazmazsa widget'ı "uygulamayı aç"a çevir
    static func perform(_ action: String) async {
        let before = state().updated
        await MainActor.run {
            if pluginAlive { NotificationCenter.default.post(name: actionNote, object: nil, userInfo: ["action": action]) }
            else { pendingAction = action }
        }
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if state().updated != before { return }
        }
        var s = state(); s.stale = true; save(s); reload()
    }
}

#if canImport(AppIntents)
// AudioPlaybackIntent: sistem bunu widget sürecinde değil UYGULAMA sürecinde çalıştırır (tür iki hedefte de olmalı).
@available(iOS 17.0, *)
struct MlToggleIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Çal / duraklat"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult { await MlShared.perform(MlShared.state().playing ? "pause" : "play"); return .result() }
}

@available(iOS 17.0, *)
struct MlNextIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Sonraki şarkı"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult { await MlShared.perform("next"); return .result() }
}

@available(iOS 17.0, *)
struct MlPrevIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Önceki şarkı"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult { await MlShared.perform("prev"); return .result() }
}
#endif
