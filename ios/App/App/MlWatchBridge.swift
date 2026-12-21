// Apple Watch köprüsü (telefon tarafı). Saat uygulaması: ios/App/MlWatch/MlWatchApp.swift.
//  - Durum: MlIosPlugin.widget() her şarkı/çal-duraklat değişiminde push() çağırır; başlık, sanatçı, çalıyor mu, beğenildi mi,
//    kapak (120 px JPEG, ortak anahtarlıktaki widget kapağından), zemin rengi ve telefonun ses düzeyi saate gider.
//  - Komut: saatten gelen "play/pause/next/prev/like" widget düğmeleriyle aynı yoldan (MlShared.actionNote → MlIosPlugin "action"
//    olayı → src/native-ios.js → web oynatıcı) işlenir. Uygulama eklentisi henüz yüklenmediyse (soğuk başlangıç) pendingAction'a yazılır.
//  - Ses: "vol+/vol-" telefonun medya ses düzeyini görünmez MPVolumeView kaydırıcısıyla 1/16 adım değiştirir (iOS'ta ses düzeyini
//    değiştirecek başka açık API yok; saatteki ikinci sayfa NowPlayingView sistemin kendi ses denetimidir).
import Foundation
import UIKit
import AVFoundation
import MediaPlayer
import WatchConnectivity

final class MlWatchBridge: NSObject, WCSessionDelegate {
    static let shared = MlWatchBridge()
    var liked = false
    private var volView: MPVolumeView?

    func start() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        if s.delegate == nil { s.delegate = self; s.activate() }
    }

    private func payload() -> [String: Any] {
        let st = MlShared.state()
        var c: [String: Any] = ["title": st.title, "artist": st.artist, "playing": st.playing, "liked": liked,
                                "color": st.color, "vol": Double(AVAudioSession.sharedInstance().outputVolume),
                                "t": Date().timeIntervalSince1970, "lang": MlL10n.lang() ?? ""]
        c["art"] = Self.small(MlShared.art())
        return c
    }

    func push() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        let c = payload()
        try? s.updateApplicationContext(c)
        if s.isReachable { s.sendMessage(c, replyHandler: nil, errorHandler: nil) }
    }

    private static func small(_ d: Data?) -> Data {
        guard let d = d, !d.isEmpty, let img = UIImage(data: d) else { return Data() }
        let side: CGFloat = 120
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let out = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
            img.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return out.jpegData(compressionQuality: 0.7) ?? Data()
    }

    private func handle(_ m: [String: Any], reply: (([String: Any]) -> Void)?) {
        guard let a = m["action"] as? String else { reply?(payload()); return }
        DispatchQueue.main.async {
            switch a {
            case "vol+": self.stepVolume(+1)
            case "vol-": self.stepVolume(-1)
            case "sync": break
            case "play", "pause", "next", "prev", "like":
                if MlShared.pluginAlive { NotificationCenter.default.post(name: MlShared.actionNote, object: nil, userInfo: ["action": a]) }
                else { MlShared.pendingAction = a }
            default: break
            }
            // web oynatıcı durumu widget() ile kendisi yeniden gönderir; burada hemen bilinen hâli yanıtla
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { reply?(self.payload()) }
        }
    }

    private func stepVolume(_ dir: Float) {
        let v = volView ?? MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))
        if v.superview == nil {
            let win = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
            win?.addSubview(v)
        }
        volView = v
        guard let slider = v.subviews.compactMap({ $0 as? UISlider }).first else { return }
        let cur = AVAudioSession.sharedInstance().outputVolume
        slider.value = max(0, min(1, cur + dir / 16))
        slider.sendActions(for: .valueChanged)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.push() }
    }

    // MARK: WCSessionDelegate
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { DispatchQueue.main.async { self.push() } }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() } // saat değişti: yeni saate bağlan
    func sessionWatchStateDidChange(_ session: WCSession) { DispatchQueue.main.async { self.push() } }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { handle(message, reply: nil) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handle(message, reply: replyHandler)
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { handle(userInfo, reply: nil) }
}
