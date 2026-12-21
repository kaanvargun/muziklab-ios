// MüzikLab Apple Watch uygulaması (watchOS 10+, tek hedefli SwiftUI uygulaması; iOS uygulamasının içinde Watch/ klasöründe gelir).
// Telefonda çalanı gösterir ve yönetir: kapak, şarkı adı/sanatçı, önceki / çal-duraklat / sonraki, beğen, ses (Digital Crown ya da
// -/+ düğmeleri). Haberleşme WatchConnectivity ile: telefon tarafı ios/App/App/MlWatchBridge.swift.
//  - Telefon → saat: updateApplicationContext (son durum, saat uygulaması kapalıyken de bekler) + erişilebilirse sendMessage (anında).
//  - Saat → telefon: sendMessage(["action": "play"|"pause"|"next"|"prev"|"like"|"vol+"|"vol-"|"sync"]). Telefonda uygulama
//    arka plandaysa iOS uygulamayı uyandırır; eylem widget düğmeleriyle aynı yoldan (MlShared.actionNote) web oynatıcıya gider.
// İkinci sayfa sistemin Şu An Çalınan görünümü (NowPlayingView): telefonun ses düzeyini Crown ile sistemin kendisi değiştirir.
import SwiftUI
import WatchConnectivity
import WatchKit

// Uygulama içi dil: telefon yükte "lang" ("tr" | "en" | "de" | "" = saat sistem dili) gönderir; saat son geleni saklar.
enum MlL10n {
    static let langs = ["tr", "en", "de"]
    static func bundle(_ lang: String?) -> Bundle {
        guard let l = lang, langs.contains(l), let p = Bundle.main.path(forResource: l, ofType: "lproj"), let b = Bundle(path: p) else { return .main }
        return b
    }
    static func s(_ key: String, _ lang: String?) -> String { bundle(lang).localizedString(forKey: key, value: nil, table: nil) }
}

final class MlPhone: NSObject, ObservableObject, WCSessionDelegate {
    @Published var title = ""
    @Published var artist = ""
    @Published var playing = false
    @Published var liked = false
    @Published var volume: Double = 0.5
    @Published var art: UIImage?
    @Published var tint = Color(red: 0.07, green: 0.07, blue: 0.07)
    @Published var reachable = false
    @Published var note = "" // yerelleştirme anahtarı ("n.…"), boşsa yok
    @Published var lang = UserDefaults.standard.string(forKey: "mlLang") ?? ""

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ action: String) {
        // anında geri bildirim: düğme durumunu tahmin et, telefonun cevabı gelince düzelir
        switch action {
        case "play": playing = true
        case "pause": playing = false
        case "like": liked.toggle()
        default: break
        }
        WKInterfaceDevice.current().play(.click)
        let s = WCSession.default
        guard s.activationState == .activated else { note = "n.connecting"; return }
        s.sendMessage(["action": action], replyHandler: { [weak self] reply in self?.apply(reply) }, errorHandler: { [weak self] _ in
            DispatchQueue.main.async { self?.note = "n.unreachable" }
        })
    }

    func apply(_ d: [String: Any]) {
        DispatchQueue.main.async {
            if let v = d["title"] as? String { self.title = v }
            if let v = d["artist"] as? String { self.artist = v }
            if let v = d["lang"] as? String { self.lang = v; UserDefaults.standard.set(v, forKey: "mlLang") }
            if let v = d["playing"] as? Bool { self.playing = v }
            if let v = d["liked"] as? Bool { self.liked = v }
            if let v = d["vol"] as? Double { self.volume = v } else if let v = d["vol"] as? Float { self.volume = Double(v) }
            if let v = d["art"] as? Data { self.art = v.isEmpty ? nil : UIImage(data: v) }
            if let hex = d["color"] as? String, let c = Self.color(hex) { self.tint = c }
            if d["title"] != nil { self.note = "" }
        }
    }

    private static func color(_ hex: String) -> Color? {
        guard hex.count == 7, hex.hasPrefix("#"), let n = Int(hex.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }

    // MARK: WCSessionDelegate
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        apply(session.receivedApplicationContext)
        DispatchQueue.main.async { self.reachable = session.isReachable }
        if session.isReachable { send("sync") }
    }
    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.reachable = session.isReachable }
        if session.isReachable { session.sendMessage(["action": "sync"], replyHandler: { [weak self] r in self?.apply(r) }, errorHandler: nil) }
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { apply(applicationContext) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { apply(message) }
}

@main
struct MlWatchApp: App {
    @StateObject private var phone = MlPhone()
    var body: some Scene {
        WindowGroup {
            TabView {
                MlControls().environmentObject(phone)
                NowPlayingView() // sistemin Şu An Çalınan'ı: telefonun ses düzeyi, AirPlay çıkışı
            }
            .tabViewStyle(.verticalPage)
        }
    }
}

struct MlControls: View {
    @EnvironmentObject var phone: MlPhone
    @State private var crown: Double = 0
    @State private var lastCrown: Double = 0
    private func t(_ k: String) -> String { MlL10n.s(k, phone.lang) }

    var body: some View {
        ZStack {
            // zemin: kapağın koyulaştırılmış rengi + bulanık kapak (Spotify "Şu an çalıyor" kartı gibi)
            phone.tint.ignoresSafeArea()
            if let img = phone.art {
                Image(uiImage: img).resizable().scaledToFill().blur(radius: 18).opacity(0.45).ignoresSafeArea()
            }
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Group {
                        if let img = phone.art { Image(uiImage: img).resizable().scaledToFill() }
                        else { Image(systemName: "music.note").font(.title3).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white.opacity(0.12)) }
                    }
                    .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(phone.title.isEmpty ? t("n.nothing") : phone.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        Text(phone.note.isEmpty ? phone.artist : t(phone.note)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 4) {
                    MlButton(icon: "backward.fill", label: t("b.prev"), size: 20) { phone.send("prev") }
                    MlButton(icon: phone.playing ? "pause.circle.fill" : "play.circle.fill",
                             label: t(phone.playing ? "b.pause" : "b.play"), size: 40) { phone.send(phone.playing ? "pause" : "play") }
                    MlButton(icon: "forward.fill", label: t("b.next"), size: 20) { phone.send("next") }
                }
                HStack(spacing: 4) {
                    MlButton(icon: "speaker.minus.fill", label: t("b.vol_down"), size: 15) { phone.send("vol-") }
                    MlButton(icon: phone.liked ? "heart.fill" : "heart", label: t(phone.liked ? "b.unlike" : "b.like"), size: 18,
                             color: phone.liked ? Color(red: 0.12, green: 0.84, blue: 0.38) : .white) { phone.send("like") }
                    MlButton(icon: "speaker.plus.fill", label: t("b.vol_up"), size: 15) { phone.send("vol+") }
                }
                ProgressView(value: phone.volume).tint(.white).accessibilityLabel(t("b.volume"))
            }
            .padding(.horizontal, 6)
        }
        // Digital Crown: her ~4 adımda bir ses kademesi
        .focusable()
        .digitalCrownRotation($crown, from: -1000, through: 1000, by: 1, sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, v in
            if v - lastCrown >= 4 { lastCrown = v; phone.send("vol+") }
            else if lastCrown - v >= 4 { lastCrown = v; phone.send("vol-") }
        }
    }
}

struct MlButton: View {
    let icon: String
    let label: String
    let size: CGFloat
    var color: Color = .white
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size)).foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 44) // dokunma hedefi ≥ 44 pt
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
