// iOS'a özel yerel köprü (JS: registerPlugin("MlIos"), src/native-ios.js):
//  - AirPlay: routePicker({x,y,w,h}) sistemin AirPlay/Bluetooth seçicisini açar (AVRoutePickerView; açık API'si olmadığından
//    görünmez seçicinin kendi düğmesine dokunulur). routeState() + "route" olayı: AirPlay'de mi, cihaz adı.
//    Ses zaten WKWebView'daki kalıcı <audio> öğesinde (natEl) çaldığı için rota değişince kesilmeden sürer; Şu An Çalınan bilgisini
//    (MPNowPlayingInfoCenter) WebKit navigator.mediaSession'dan kendisi doldurur (stems-ui.js), burada elle yazılmaz.
//  - Widget: widget({title,artist,art,playing}) durumu + kapağı ortak anahtarlığa yazar (MlShared), widget'ı yeniler;
//    widget düğmeleri (MlToggleIntent/MlNextIntent/MlPrevIntent) "action" olayıyla JS'e gelir, JS ack() ile onaylar.
import Foundation
import UIKit
import AVFoundation
import AVKit
import Capacitor

@objc(MlIosPlugin)
public class MlIosPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MlIosPlugin"
    public let jsName = "MlIos"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "routePicker", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "routeState", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "widget", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "ack", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "instagramStory", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setLang", returnType: CAPPluginReturnPromise),
    ]

    private var picker: AVRoutePickerView?
    private var artUrl = ""
    private var last = MlNowState()

    override public func load() {
        last = MlShared.state()
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(widgetAction(_:)), name: MlShared.actionNote, object: nil)
        MlShared.pluginAlive = true
        if let a = MlShared.pendingAction { // uygulamayı widget düğmesi başlattı
            MlShared.pendingAction = nil
            notifyListeners("action", data: ["action": a], retainUntilConsumed: true)
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    // ---------- AirPlay ----------
    private func route() -> [String: Any] {
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        let air = outs.first { $0.portType == .airPlay }
        let ext: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .carAudio, .HDMI, .usbAudio]
        let other = outs.first { ext.contains($0.portType) }
        return ["airplay": air != nil, "name": (air ?? other)?.portName ?? "", "external": air != nil || other != nil]
    }

    @objc private func routeChanged() { notifyListeners("route", data: route()) }

    @objc func routeState(_ call: CAPPluginCall) { call.resolve(route()) }

    @objc func routePicker(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let host = self.bridge?.viewController?.view else { return call.reject("görünüm yok") }
            let p = self.picker ?? AVRoutePickerView()
            p.prioritizesVideoDevices = false
            p.alpha = 0.011 // görünmez ama dokunulabilir: iPad'de açılır pencere düğmenin yerine bağlanır
            p.isUserInteractionEnabled = false
            let x = call.getDouble("x") ?? Double(host.bounds.midX), y = call.getDouble("y") ?? Double(host.bounds.midY)
            p.frame = CGRect(x: x, y: y, width: max(call.getDouble("w") ?? 44, 1), height: max(call.getDouble("h") ?? 44, 1))
            if p.superview == nil { host.addSubview(p) }
            self.picker = p
            p.layoutIfNeeded()
            guard let b = Self.button(in: p) else { return call.reject("AirPlay seçicisi açılamadı") }
            b.sendActions(for: .touchUpInside)
            call.resolve(self.route())
        }
    }

    private static func button(in v: UIView) -> UIButton? {
        if let b = v as? UIButton { return b }
        for s in v.subviews { if let b = button(in: s) { return b } }
        return nil
    }

    // ---------- Instagram Hikâye (src/app/shell/shareKit.js) ----------
    // instagram-stories://share + pasteboard "com.instagram.sharedSticker.backgroundImage" (1080x1920 PNG, 5 dk geçerli).
    // Instagram yüklü değilse (canOpenURL; Info.plist LSApplicationQueriesSchemes: instagram-stories) reddeder -> JS genel paylaşıma düşer.
    @objc func instagramStory(_ call: CAPPluginCall) {
        guard let b64 = call.getString("data"), let data = Data(base64Encoded: b64) else { return call.reject("görsel yok") }
        DispatchQueue.main.async {
            let appId = Bundle.main.bundleIdentifier ?? "net.vargun.muziklab"
            guard let url = URL(string: "instagram-stories://share?source_application=\(appId)"), UIApplication.shared.canOpenURL(url) else { return call.reject("instagram-yok") }
            UIPasteboard.general.setItems([["com.instagram.sharedSticker.backgroundImage": data]], options: [.expirationDate: Date().addingTimeInterval(300)])
            UIApplication.shared.open(url, options: [:]) { ok in ok ? call.resolve() : call.reject("açılamadı") }
        }
    }

    // ---------- Dil ----------
    // uygulama içi dil ("tr" | "en" | "de", src/native-ios.js): ortak anahtarlığa yazılır; widget yenilenir, saate de gider
    @objc func setLang(_ call: CAPPluginCall) {
        let l = call.getString("lang") ?? ""
        if MlL10n.setLang(l) {
            DispatchQueue.main.async { MlShared.reloadAll(); MlWatchBridge.shared.push() }
        }
        call.resolve()
    }

    // ---------- Widget ----------
    @objc func ack(_ call: CAPPluginCall) {
        var s = MlShared.state(); s.updated = Date().timeIntervalSince1970; s.stale = false; MlShared.save(s)
        call.resolve()
    }

    @objc func widget(_ call: CAPPluginCall) {
        DispatchQueue.main.async { self.widgetMain(call) } // last/artUrl yalnız ana iş parçacığında (kapak tamamlayıcısıyla yarışmasın)
    }

    private func widgetMain(_ call: CAPPluginCall) {
        let s = MlNowState(title: call.getString("title") ?? "", artist: call.getString("artist") ?? "",
                           playing: call.getBool("playing") ?? false, color: last.color, stale: false,
                           updated: Date().timeIntervalSince1970)
        let art = call.getString("art") ?? ""
        let changed = s.title != last.title || s.artist != last.artist || s.playing != last.playing || last.stale
        if art != artUrl, let u = URL(string: art), art.hasPrefix("http") {
            artUrl = art
            URLSession.shared.dataTask(with: u) { [weak self] d, _, _ in
                guard let d = d, let img = UIImage(data: d) else { return }
                let (jpg, hex) = Self.thumb(img)
                DispatchQueue.main.async {
                    // kapak inerken şarkı değiştiyse eski kapağı/durumu yazma; yalnız rengi güncel duruma ekle
                    guard let self = self, self.artUrl == art else { return }
                    if let jpg = jpg { MlShared.saveArt(jpg) }
                    var cur = self.last; cur.color = hex; cur.updated = Date().timeIntervalSince1970
                    self.last = cur; MlShared.save(cur); MlShared.reload(); MlWatchBridge.shared.push()
                }
            }.resume()
        } else if art.isEmpty, artUrl != "" {
            artUrl = ""; MlShared.saveArt(Data())
        }
        last = s
        MlShared.save(s)
        if changed { MlShared.reload() }
        let liked = call.getBool("liked") ?? false // Apple Watch (MlWatchBridge): beğen düğmesinin durumu
        if changed || liked != MlWatchBridge.shared.liked { MlWatchBridge.shared.liked = liked; MlWatchBridge.shared.push() }
        call.resolve()
    }

    @objc private func widgetAction(_ n: Notification) {
        if let a = n.userInfo?["action"] as? String { notifyListeners("action", data: ["action": a], retainUntilConsumed: true) }
    }

    // kapak: 300 px kare JPEG (anahtarlıkta küçük kalsın) + ortalama renk (koyulaştırılmış) widget zemini için
    private static func thumb(_ img: UIImage) -> (Data?, String) {
        let side: CGFloat = 300
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
            let s = img.size, k = max(side / max(s.width, 1), side / max(s.height, 1))
            let w = s.width * k, h = s.height * k
            img.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        var hex = ""
        var p = [UInt8](repeating: 0, count: 4) // RGBA sırası bizim bağlamımızda sabit
        let drawn: Bool = p.withUnsafeMutableBytes { buf in
            guard let cg = small.cgImage, let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        if drawn {
            let k = 0.45 // koyulaştır: beyaz yazı okunsun
            hex = String(format: "#%02x%02x%02x", Int(Double(p[0]) * k), Int(Double(p[1]) * k), Int(Double(p[2]) * k))
        }
        return (small.jpegData(compressionQuality: 0.8), hex)
    }
}
