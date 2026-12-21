// MüzikLab ana ekran / kilit ekranı widget'ı (Spotify widget'ı gibi sade): kapak, şarkı, sanatçı; iOS 17+ çal/duraklat ve
// önceki/sonraki düğmeleri (AppIntent, uygulama sürecinde çalışır), iOS 16'da dokununca uygulama açılır.
// Veri: uygulamanın ortak anahtarlığa yazdığı son durum (MlShared.swift). Uygulama şarkı/durum değişince widget'ı yeniler.
// Renkler DESIGN.md: zemin #070605, vurgu #f0603f, vurgu üstü #160805; zemin kapağın koyulaştırılmış rengine iner.
import WidgetKit
import SwiftUI
import UIKit
import AppIntents

struct MlEntry: TimelineEntry {
    let date: Date
    let s: MlNowState
    let art: UIImage?
    var lang: String? = nil // uygulama içi dil (MlL10n); nil = sistem dili
}

struct MlProvider: TimelineProvider {
    func placeholder(in context: Context) -> MlEntry { MlEntry(date: Date(), s: MlNowState(title: MlL10n.s("w.placeholder.title"), artist: MlL10n.s("w.placeholder.artist")), art: nil, lang: MlL10n.lang()) }
    func getSnapshot(in context: Context, completion: @escaping (MlEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MlEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .never)) // uygulama değişince reloadTimelines çağırır
    }
    private func entry() -> MlEntry {
        let d = MlShared.art()
        return MlEntry(date: Date(), s: MlShared.state(), art: d.flatMap { $0.isEmpty ? nil : UIImage(data: $0) }, lang: MlL10n.lang())
    }
}

private let zemin = Color(red: 7 / 255, green: 6 / 255, blue: 5 / 255)
private let vurgu = Color(red: 240 / 255, green: 96 / 255, blue: 63 / 255)
private let vurguUst = Color(red: 22 / 255, green: 8 / 255, blue: 5 / 255)

private func renk(_ hex: String) -> Color {
    guard hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return Color(white: 0.16) }
    return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
}

extension View {
    @ViewBuilder func mlBackground(_ c: Color) -> some View {
        let g = LinearGradient(colors: [c, zemin], startPoint: .top, endPoint: .bottom)
        if #available(iOS 17.0, *) { containerBackground(for: .widget) { g } } else { padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).background(g) }
    }
}

struct Kapak: View {
    let img: UIImage?
    var body: some View {
        if let img = img {
            Image(uiImage: img).resizable().aspectRatio(1, contentMode: .fill)
        } else {
            ZStack { Color(white: 0.18); Image(systemName: "music.note").font(.system(size: 26, weight: .semibold)).foregroundColor(Color(white: 0.6)) }
        }
    }
}

struct Dugmeler: View {
    let s: MlNowState
    var lang: String? = nil
    var body: some View {
        if #available(iOS 17.0, *), !s.stale, !s.title.isEmpty {
            HStack(spacing: 18) {
                Button(intent: MlPrevIntent()) { Image(systemName: "backward.end.fill").font(.system(size: 18)) }
                    .buttonStyle(.plain).foregroundColor(.white).accessibilityLabel(MlL10n.s("w.prev", lang))
                Button(intent: MlToggleIntent()) {
                    Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .bold))
                        .foregroundColor(vurguUst).frame(width: 36, height: 36).background(Circle().fill(vurgu))
                }.buttonStyle(.plain).accessibilityLabel(MlL10n.s(s.playing ? "w.pause" : "w.play", lang))
                Button(intent: MlNextIntent()) { Image(systemName: "forward.end.fill").font(.system(size: 18)) }
                    .buttonStyle(.plain).foregroundColor(.white).accessibilityLabel(MlL10n.s("w.next", lang))
            }
        } else {
            Text(MlL10n.s(s.title.isEmpty ? "w.tap.play" : "w.tap.resume", lang)).font(.system(size: 12, weight: .medium)).foregroundColor(Color(white: 0.7))
        }
    }
}

struct MlWidgetView: View {
    @Environment(\.widgetFamily) var family
    let e: MlEntry
    var title: String { e.s.title.isEmpty ? "MüzikLab" : e.s.title }
    var artist: String { e.s.title.isEmpty ? MlL10n.s("w.empty.artist", e.lang) : e.s.artist }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(e.s.title.isEmpty ? "MüzikLab" : "♪ \(e.s.title)")
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(1)
                Text(artist).font(.caption).lineLimit(1).opacity(0.8)
                Label(MlL10n.s(e.s.playing ? "w.playing" : "w.paused", e.lang), systemImage: e.s.playing ? "waveform" : "pause.fill").font(.caption2).opacity(0.7)
            }.frame(maxWidth: .infinity, alignment: .leading).mlAccessory()
        case .systemMedium:
            HStack(spacing: 12) {
                Kapak(img: e.art).frame(width: 118, height: 118).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .bold)).foregroundColor(.white).lineLimit(2)
                    Text(artist).font(.system(size: 13)).foregroundColor(Color(white: 0.72)).lineLimit(1)
                    Spacer(minLength: 6)
                    Dugmeler(s: e.s, lang: e.lang)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.mlBackground(renk(e.s.color))
        default: // systemSmall: Spotify gibi büyük kapak + ad
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Kapak(img: e.art).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 4))
                    Spacer()
                    if #available(iOS 17.0, *), !e.s.stale, !e.s.title.isEmpty {
                        Button(intent: MlToggleIntent()) {
                            Image(systemName: e.s.playing ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .bold))
                                .foregroundColor(vurguUst).frame(width: 32, height: 32).background(Circle().fill(vurgu))
                        }.buttonStyle(.plain).accessibilityLabel(MlL10n.s(e.s.playing ? "w.pause" : "w.play", e.lang))
                    }
                }
                Spacer(minLength: 0)
                Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(2)
                Text(artist).font(.system(size: 12)).foregroundColor(Color(white: 0.72)).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).mlBackground(renk(e.s.color))
        }
    }

    @ViewBuilder var circular: some View {
        if #available(iOS 17.0, *), !e.s.stale, !e.s.title.isEmpty {
            Button(intent: MlToggleIntent()) {
                ZStack { AccessoryWidgetBackground(); Image(systemName: e.s.playing ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .bold)) }
            }.buttonStyle(.plain).mlAccessory()
        } else {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "music.note").font(.system(size: 20, weight: .bold)) }.mlAccessory()
        }
    }
}

extension View {
    @ViewBuilder func mlAccessory() -> some View {
        if #available(iOS 17.0, *) { containerBackground(for: .widget) { Color.clear } } else { self }
    }
}

struct MlNowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MlShared.kind, provider: MlProvider()) { e in MlWidgetView(e: e) }
            .configurationDisplayName("w.name") // galeri adı: sistem dili (Localizable.strings)
            .description("w.desc")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

@main
struct MlWidgetBundle: WidgetBundle {
    var body: some Widget { MlNowPlayingWidget() }
}
