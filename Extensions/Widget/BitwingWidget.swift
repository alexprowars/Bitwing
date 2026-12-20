import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: ActivitySnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, snapshot: .init(date: .now, servers: 1, downloads: 2, uploads: 4,
              down: 12465024, up: 2555010, free: 212245555000, language: "system"))
    }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: .now, snapshot: .read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        completion(Timeline(entries: [Entry(date: now, snapshot: .read())], policy: .after(now.addingTimeInterval(900))))
    }
}

struct ActivityView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    private var russian: Bool {
        switch entry.snapshot?.language {
        case "ru": true
        case "en": false
        default: Locale.preferredLanguages.first?.hasPrefix("ru") == true
        }
    }

    private func bytes(_ value: Int64) -> String {
        let units = russian ? ["Б", "КБ", "МБ", "ГБ", "ТБ", "ПБ"] : ["B", "KB", "MB", "GB", "TB", "PB"]
        var number = Double(value)
        var index = 0
        while number >= 1024 && index < units.count - 1 { index += 1; number /= 1024 }
        return number.formatted(.number.precision(.fractionLength(0...1))) + " " + units[index]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Bitwing", systemImage: "arrow.down.circle.fill").font(.headline).foregroundStyle(.tint)
                Spacer(minLength: 0)
                if family == .systemMedium, let snapshot = entry.snapshot {
                    Text(snapshot.date, style: .time).foregroundStyle(.secondary).font(.caption)
                }
            }
            if let value = entry.snapshot, value.servers > 0 {
                Spacer(minLength: 2)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        speed(value.down, "arrow.down", .green)
                        speed(value.up, "arrow.up", .red)
                    }
                    if family == .systemMedium {
                        Divider()
                        VStack(alignment: .leading, spacing: 5) {
                            Text((russian ? "Загрузки  " : "Downloads  ") + String(value.downloads))
                            Text((russian ? "Раздачи  " : "Seeding  ") + String(value.uploads))
                        }.font(.subheadline)
                    }
                }
                Spacer(minLength: 1)
                HStack {
                    if family == .systemSmall {
                        Text((russian ? "Загрузки  " : "Downloads  ") + String(value.downloads))
                        Spacer(minLength: 2)
                        Text(value.date, style: .time)
                    } else if let free = value.free {
                        Label((russian ? "Свободно  " : "Free  ") + bytes(free), systemImage: "internaldrive")
                    } else {
                        Label((russian ? "Серверы  " : "Servers  ") + String(value.servers), systemImage: "server.rack")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                Spacer()
                Text(russian ? "Откройте Bitwing и подключите сервер" : "Open Bitwing and connect a server")
                    .foregroundStyle(.secondary).font(.callout).lineLimit(3)
                Spacer()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
        .containerBackground(.background, for: .widget)
    }

    private func speed(_ value: Int64, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(bytes(value) + (russian ? "/с" : "/s"))
        }.font(.system(.headline, design: .rounded))
    }
}

@main
struct BitwingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BitwingActivity", provider: Provider()) { entry in
            ActivityView(entry: entry)
        }
        .configurationDisplayName("Bitwing")
        .description("Скорость, загрузки и свободное место")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
