import SwiftUI
import Charts
import TorrentKit

struct StatisticsView: View {
    let source: Store
    @State private var minutes = 15
    @State private var cursor: Date?

    var body: some View {
        let library = source.library
        let stats = library.stats
        let end = source.lastSync ?? Date()
        let start = end.addingTimeInterval(-Double(minutes * 60))
        let points = source.history.samples.filter { $0.id >= start }
        let current = selected(points)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 24) {
                    headline(L("Загрузка"), .blue, current?.down, "arrow.down.circle.fill")
                    headline(L("Отдача"), .green, current?.up, "arrow.up.circle.fill")
                    Spacer()
                    Picker(L("Период"), selection: $minutes) {
                        ForEach([1, 5, 15, 60], id: \.self) { Text(L("%@ мин", $0)).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                graph(points, start, end, current)
                    .frame(height: 222)
                HStack {
                    Text(L("Пик загрузки") + "  " + Display.rate(points.map(\.down).max() ?? 0))
                    Spacer()
                    Text(L("Пик отдачи") + "  " + Display.rate(points.map(\.up).max() ?? 0))
                    Spacer()
                    if let date = current?.id {
                        Text(date, format: .dateTime.hour().minute().second())
                    }
                }.monospacedDigit().foregroundStyle(.secondary).font(.callout)
                Divider()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 276), spacing: 32, alignment: .top)], spacing: 18) {
                    block(
                        L("Трафик"), "arrow.up.arrow.down",
                        [
                            (L("Загружено за сессию"), Display.bytes(library.sessionDownload)),
                            (L("Отдано за сессию"), Display.bytes(library.sessionUpload)),
                            (L("Загружено всего"), Display.bytes(library.allTimeDownload)),
                            (L("Отдано всего"), Display.bytes(library.allTimeUpload)),
                            (L("Рейтинг"), library.globalRatio.map(Display.ratio) ?? "—"),
                            (L("Потери за сессию"), stats.wasted.map(Display.bytes) ?? "—"),
                        ])
                    block(
                        L("Соединение"), "network",
                        [
                            (L("Подключения к пирам"), stats.peers.map(String.init) ?? "—"),
                            (L("Узлы DHT"), String(library.dhtNodes)),
                            (L("Анонсы в очереди"), stats.announces.map(String.init) ?? "—"),
                            (L("Активные загрузки"), String(library.activeDownloads)),
                            (L("Все раздачи"), String(library.items.count)),
                            (L("Свободно"), library.freeSpace.map(Display.bytes) ?? "—"),
                        ])
                    block(
                        L("Диск и кеш"), "internaldrive",
                        [
                            (L("Попадания в кеш"), metric(stats.readHits, "%")),
                            (L("Перегрузка чтения"), metric(stats.readOverload, "%")),
                            (L("Перегрузка записи"), metric(stats.writeOverload, "%")),
                            (L("Буферы"), stats.buffers.map(Display.bytes) ?? "—"),
                            (L("Операции в очереди"), stats.ioJobs.map(String.init) ?? "—"),
                            (L("Размер очереди"), stats.queuedBytes.map(Display.bytes) ?? "—"),
                            (L("Среднее ожидание"), metric(stats.queueTime, L(" мкс"))),
                            (L("Задержка запроса"), metric(stats.latency, L(" мкс"))),
                        ])
                }
            }.padding(24)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: minutes) { cursor = nil }
    }

    private func selected(_ points: [SpeedSample]) -> SpeedSample? {
        guard let cursor else { return points.last }
        let item = points.min { abs($0.id.timeIntervalSince(cursor)) < abs($1.id.timeIntervalSince(cursor)) }
        guard let item, abs(item.id.timeIntervalSince(cursor)) < 6 else { return points.last }
        return item
    }

    private func graph(_ samples: [SpeedSample], _ start: Date, _ end: Date, _ selected: SpeedSample?) -> some View {
        let peak = samples.map { max($0.down, $0.up) }.max() ?? 0
        return Chart {
            ForEach(samples) { point in
                LineMark(
                    x: .value("Time", point.id), y: .value("Down", Double(point.down)),
                    series: .value("Series", "d\(point.segment)")
                )
                .foregroundStyle(.blue).lineStyle(StrokeStyle(lineWidth: 2))
                LineMark(
                    x: .value("Time", point.id), y: .value("Up", Double(point.up)),
                    series: .value("Series", "u\(point.segment)")
                )
                .foregroundStyle(.green).lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 3]))
            }
            if let selected {
                RuleMark(x: .value("Time", selected.id)).foregroundStyle(.secondary.opacity(0.35))
                PointMark(x: .value("Time", selected.id), y: .value("Down", Double(selected.down))).foregroundStyle(
                    .blue)
                PointMark(x: .value("Time", selected.id), y: .value("Up", Double(selected.up))).foregroundStyle(.green)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...max(1024, Double(peak) * 1.08))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let y = value.as(Double.self), let amount = Int64(exactly: y.rounded()) {
                        Text(Display.rate(amount))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let point) = phase, let plot = proxy.plotFrame, geo[plot].contains(point) {
                        cursor = proxy.value(atX: point.x - geo[plot].minX)
                    } else {
                        cursor = nil
                    }
                }
            }
        }
    }

    private func metric(_ value: Double?, _ unit: String) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(0...2))) + unit } ?? "—"
    }

    private func headline(_ title: String, _ color: Color, _ value: Int64?, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).foregroundStyle(color).fontWeight(.medium)
            Text(value.map(Display.rate) ?? "—").monospacedDigit().font(.title2.bold())
        }
    }

    private func block(_ title: String, _ icon: String, _ items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).font(.headline).padding(.bottom, 3)
            ForEach(items.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(items[i].0).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(items[i].1).monospacedDigit().fixedSize()
                }
            }
        }.textSelection(.enabled)
    }
}
