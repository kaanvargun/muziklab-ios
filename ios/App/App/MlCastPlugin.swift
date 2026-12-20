import Foundation
import UIKit
import Capacitor
import GoogleCast

// Chromecast (Google Cast) köprüsü, iOS: Google Cast iOS SDK (SPM GoogleCastDynamic). Android MlCastPlugin.java ile AYNI JS arayüzü
// (src/app/cast.js nativeBackend):
//  setup → { state, device }; choose (cihaz seçici); end; play; pause; seek { t };
//  qload { items: [{ url, contentType, title, artist, album, image, duration, id }], start, t, autoplay, repeat: off|all|one };
//  qinsert { items, before: itemId (0 = sona) }; qremove { ids }; qjump { id }; qrepeat { repeat }; peek → { status? }.
// Olaylar: "state" { state: NO_DEVICES_AVAILABLE|NOT_CONNECTED|CONNECTING|CONNECTED, device },
//          "status" { state, idle, pos, dur, cid, item, ids, items: [{ itemId, id, title, artist, album, image, duration, url }], repeat }.
// Alıcı: Varsayılan Medya Alıcısı (CC1AD845). Info.plist: NSBonjourServices + NSLocalNetworkUsageDescription.
// Cast API'si yalnız ana iş parçacığında (eklenti yöntemleri arka planda gelir).
@objc(MlCastPlugin)
public class MlCastPlugin: CAPPlugin, CAPBridgedPlugin, GCKSessionManagerListener, GCKRemoteMediaClientListener, GCKMediaQueueDelegate, GCKRequestDelegate {
    public let identifier = "MlCastPlugin"
    public let jsName = "MlCast"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "setup", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "choose", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "end", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "play", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "pause", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "seek", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "rate", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "qload", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "qinsert", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "qremove", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "qjump", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "qrepeat", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "peek", returnType: CAPPluginReturnPromise),
    ]

    private var ready = false
    private var client: GCKRemoteMediaClient?
    private var pending: [Int: CAPPluginCall] = [:]

    private func ui(_ f: @escaping () -> Void) { if Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) } }
    private static func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    private func configure() {
        if ready { return }
        ready = true
        if !GCKCastContext.isSharedInstanceInitialized() {
            let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
            let options = GCKCastOptions(discoveryCriteria: criteria)
            options.startDiscoveryAfterFirstTapOnCastButton = false // düğme cihaz bulununca görünür: keşif hemen başlasın
            options.stopReceiverApplicationWhenEndingSession = true
            GCKCastContext.setSharedInstanceWith(options)
        }
        let ctx = GCKCastContext.sharedInstance()
        ctx.sessionManager.add(self)
        NotificationCenter.default.addObserver(self, selector: #selector(castStateChanged), name: .gckCastStateDidChange, object: nil)
        ctx.discoveryManager.startDiscovery()
        bind(ctx.sessionManager.currentCastSession)
    }

    override public func load() { ui { self.configure() } }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc func castStateChanged() { state() }

    @objc func setup(_ call: CAPPluginCall) { ui { self.configure(); call.resolve(self.stateObj()) } }

    @objc func choose(_ call: CAPPluginCall) {
        ui { self.configure(); GCKCastContext.sharedInstance().presentCastDialog(); call.resolve() }
    }

    @objc func end(_ call: CAPPluginCall) {
        ui { GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true); call.resolve() }
    }

    @objc func play(_ call: CAPPluginCall) { ui { self.client?.play(); call.resolve() } }
    @objc func pause(_ call: CAPPluginCall) { ui { self.client?.pause(); call.resolve() } }

    @objc func seek(_ call: CAPPluginCall) {
        let t = call.getDouble("t") ?? 0
        ui {
            let o = GCKMediaSeekOptions()
            o.interval = t
            self.client?.seek(with: o)
            call.resolve()
        }
    }

    // oynatma hızı (0,5–2x): Varsayılan Medya Alıcısı SET_PLAYBACK_RATE (Android MlCastPlugin.rate ile aynı: {r})
    @objc func rate(_ call: CAPPluginCall) {
        let r = Float(max(0.5, min(2.0, call.getDouble("r") ?? 1.0)))
        ui {
            guard let c = self.client else { return call.reject("oturum yok") }
            self.track(c.setPlaybackRate(r), call)
        }
    }

    private static func repeatMode(_ s: String?) -> GCKMediaRepeatMode {
        switch s { case "all": return .all; case "one": return .single; default: return .off }
    }

    private func objs(_ call: CAPPluginCall, _ key: String) -> [JSObject] { (call.getArray(key) ?? []).compactMap { $0 as? JSObject } }

    private func mediaInfo(_ o: JSObject) -> GCKMediaInformation? {
        guard let s = o["url"] as? String, let url = URL(string: s) else { return nil }
        let md = GCKMediaMetadata(metadataType: .musicTrack)
        md.setString(o["title"] as? String ?? "", forKey: kGCKMetadataKeyTitle)
        md.setString(o["artist"] as? String ?? "", forKey: kGCKMetadataKeyArtist)
        md.setString(o["album"] as? String ?? "", forKey: kGCKMetadataKeyAlbumTitle)
        if let im = o["image"] as? String, !im.isEmpty, let iu = URL(string: im) { md.addImage(GCKImage(url: iu, width: 544, height: 544)) }
        let b = GCKMediaInformationBuilder(contentURL: url)
        b.contentID = s
        b.streamType = .buffered
        b.contentType = o["contentType"] as? String ?? "audio/mp4"
        b.metadata = md
        let d = Self.num(o["duration"])
        if d > 0 { b.streamDuration = d }
        b.customData = ["id": o["id"] as? String ?? ""]
        return b.build()
    }

    private func queueItem(_ o: JSObject, autoplay: Bool = true, start: Double = 0) -> GCKMediaQueueItem? {
        guard let mi = mediaInfo(o) else { return nil }
        let b = GCKMediaQueueItemBuilder()
        b.mediaInformation = mi
        b.autoplay = autoplay
        b.preloadTime = 20
        if start > 0 { b.startTime = start }
        return b.build()
    }

    private func track(_ r: GCKRequest, _ call: CAPPluginCall) { r.delegate = self; pending[r.requestID] = call }

    @objc func qload(_ call: CAPPluginCall) {
        let arr = objs(call, "items")
        let start = call.getInt("start") ?? 0, t = call.getDouble("t") ?? 0, autoplay = call.getBool("autoplay") ?? true
        let rep = Self.repeatMode(call.getString("repeat"))
        ui {
            guard let c = self.client else { call.reject("oturum yok"); return }
            var items: [GCKMediaQueueItem] = [], si = 0
            for (k, o) in arr.enumerated() {
                guard let it = self.queueItem(o, autoplay: k == start ? autoplay : true, start: k == start ? t : 0) else { continue }
                if k == start { si = items.count }
                items.append(it)
            }
            if items.isEmpty { call.reject("boş kuyruk"); return }
            let q = GCKMediaQueueDataBuilder(queueType: .generic)
            q.items = items
            q.startIndex = UInt(si)
            q.startTime = t
            q.repeatMode = rep
            let r = GCKMediaLoadRequestDataBuilder()
            r.queueData = q.build()
            r.autoplay = NSNumber(value: autoplay)
            r.startTime = t
            self.track(c.loadMedia(with: r.build()), call)
        }
    }

    @objc func qinsert(_ call: CAPPluginCall) {
        let arr = objs(call, "items"), before = call.getInt("before") ?? 0
        ui {
            guard let c = self.client else { call.reject("oturum yok"); return }
            let items = arr.compactMap { self.queueItem($0) }
            if items.isEmpty { call.resolve(); return }
            self.track(c.queueInsert(items, beforeItemWithID: before > 0 ? UInt(before) : kGCKMediaQueueInvalidItemID), call)
        }
    }

    @objc func qremove(_ call: CAPPluginCall) {
        let ids = (call.getArray("ids") ?? []).map { NSNumber(value: Int(Self.num($0))) }.filter { $0.intValue > 0 }
        ui {
            guard let c = self.client else { call.reject("oturum yok"); return }
            if ids.isEmpty { call.resolve(); return }
            self.track(c.queueRemoveItems(withIDs: ids), call)
        }
    }

    @objc func qjump(_ call: CAPPluginCall) {
        let id = call.getInt("id") ?? 0
        ui {
            guard let c = self.client, id > 0 else { call.reject("oturum yok"); return }
            self.track(c.queueJumpToItem(withID: UInt(id)), call)
        }
    }

    @objc func qrepeat(_ call: CAPPluginCall) {
        let rep = Self.repeatMode(call.getString("repeat"))
        ui {
            guard let c = self.client else { call.reject("oturum yok"); return }
            self.track(c.queueSetRepeatMode(rep), call)
        }
    }

    @objc func peek(_ call: CAPPluginCall) {
        ui {
            if let s = self.statusObj() { call.resolve(["status": s]) } else { call.resolve([:]) }
        }
    }

    // ---------- GCKRequestDelegate ----------
    public func requestDidComplete(_ request: GCKRequest) { pending.removeValue(forKey: request.requestID)?.resolve() }
    public func request(_ request: GCKRequest, didFailWithError error: GCKError) { pending.removeValue(forKey: request.requestID)?.reject("istek başarısız: \(error.localizedDescription)") }
    public func request(_ request: GCKRequest, didAbortWith abortReason: GCKRequestAbortReason) { pending.removeValue(forKey: request.requestID)?.reject("istek iptal") }

    // ---------- oturum ----------
    public func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKSession) { bind(session); state() }
    public func sessionManager(_ sessionManager: GCKSessionManager, didResume session: GCKSession) { bind(session); state() }
    public func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession, withError error: Error?) { unbind(); state() }
    public func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKSession, withError error: Error) { state() }

    private func bind(_ session: GCKSession?) {
        let c = session?.remoteMediaClient
        if c === client { return }
        unbind()
        client = c
        c?.add(self)
        c?.mediaQueue.add(self)
        status()
    }

    private func unbind() {
        client?.remove(self)
        client?.mediaQueue.remove(self)
        client = nil
    }

    // ---------- medya durumu ----------
    public func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) { status() }
    public func remoteMediaClientDidUpdateQueue(_ client: GCKRemoteMediaClient) { status() }
    public func mediaQueueDidReloadItems(_ queue: GCKMediaQueue) { status() }
    public func mediaQueue(_ queue: GCKMediaQueue, didInsertItemsIn range: NSRange) { status() }
    public func mediaQueue(_ queue: GCKMediaQueue, didRemoveItemsAtIndexes indexes: [NSNumber]) { status() }
    public func mediaQueue(_ queue: GCKMediaQueue, didUpdateItemsAtIndexes indexes: [NSNumber]) { status() }

    private func stateObj() -> [String: Any] {
        var st = "NO_DEVICES_AVAILABLE", dev = ""
        if ready {
            let ctx = GCKCastContext.sharedInstance()
            switch ctx.castState {
            case .notConnected: st = "NOT_CONNECTED"
            case .connecting: st = "CONNECTING"
            case .connected: st = "CONNECTED"
            default: st = "NO_DEVICES_AVAILABLE"
            }
            dev = ctx.sessionManager.currentCastSession?.device.friendlyName ?? ""
        }
        return ["state": st, "device": dev]
    }

    private func state() { notifyListeners("state", data: stateObj()) }

    private static func info(_ mi: GCKMediaInformation?) -> [String: Any] {
        guard let mi = mi else { return [:] }
        var o: [String: Any] = [:]
        let url = mi.contentURL?.absoluteString ?? mi.contentID ?? ""
        o["url"] = url
        if let cd = mi.customData as? [String: Any], let id = cd["id"] as? String { o["id"] = id }
        if let md = mi.metadata {
            o["title"] = md.string(forKey: kGCKMetadataKeyTitle) ?? ""
            o["artist"] = md.string(forKey: kGCKMetadataKeyArtist) ?? ""
            o["album"] = md.string(forKey: kGCKMetadataKeyAlbumTitle) ?? ""
            if let im = md.images().first as? GCKImage { o["image"] = im.url.absoluteString }
        }
        let d = mi.streamDuration
        if d.isFinite && d > 0 { o["duration"] = d }
        return o
    }

    private func statusObj() -> [String: Any]? {
        guard let c = client, let ms = c.mediaStatus else { return nil }
        var st = "IDLE", idle = ""
        switch ms.playerState {
        case .playing: st = "PLAYING"
        case .paused: st = "PAUSED"
        case .buffering, .loading: st = "BUFFERING"
        default: st = "IDLE"
        }
        if st == "IDLE" {
            switch ms.idleReason {
            case .finished: idle = "FINISHED"
            case .interrupted: idle = "INTERRUPTED"
            case .error: idle = "ERROR"
            case .cancelled: idle = "CANCELLED"
            default: idle = ""
            }
        }
        var o: [String: Any] = ["state": st, "idle": idle]
        let pos = c.approximateStreamPosition()
        o["pos"] = pos.isFinite ? max(0, pos) : 0
        o["rate"] = Double(ms.playbackRate)
        let d = ms.mediaInformation?.streamDuration ?? 0
        o["dur"] = d.isFinite ? max(0, d) : 0
        let cur = Self.info(ms.mediaInformation)
        o["cid"] = cur["url"] as? String ?? ""
        o["item"] = Int(ms.currentItemID)
        switch ms.queueRepeatMode {
        case .all, .allAndShuffle: o["repeat"] = "all"
        case .single: o["repeat"] = "one"
        default: o["repeat"] = "off"
        }
        // kuyruk: tam itemId listesi GCKMediaQueue'dan (künye önbellekte varsa), yoksa durumdaki öğelerden
        let q = c.mediaQueue
        var ids: [Int] = [], items: [[String: Any]] = []
        if q.itemCount > 0 {
            for i in 0..<q.itemCount {
                let iid = q.itemID(at: i)
                ids.append(Int(iid))
                if let it = q.item(at: i, fetchIfNeeded: true) { var x = Self.info(it.mediaInformation); x["itemId"] = Int(it.itemID); items.append(x) }
            }
        } else {
            for i in 0..<ms.queueItemCount {
                guard let it = ms.queueItem(at: i) else { continue }
                ids.append(Int(it.itemID))
                var x = Self.info(it.mediaInformation); x["itemId"] = Int(it.itemID); items.append(x)
            }
        }
        if ms.currentItemID != kGCKMediaQueueInvalidItemID && !cur.isEmpty { var x = cur; x["itemId"] = Int(ms.currentItemID); items.append(x) }
        if !ids.isEmpty { o["ids"] = ids }
        o["items"] = items
        return o
    }

    private func status() { if let o = statusObj() { notifyListeners("status", data: o) } }
}

// Capacitor köprüsü: uygulama içi eklentiler (MlCast) burada kaydedilir (CapacitorView bunu kullanır)
class MlBridgeViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(MlCastPlugin())
        bridge?.registerPluginInstance(MlIosPlugin()) // AirPlay seçici + widget köprüsü (MlIosPlugin.swift)
    }
}
