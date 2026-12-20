import SwiftUI
import TorrentKit

struct Overview: View {
    let item: Transfer
    let info: Properties
    let pieces: [Int]

    private struct Field: Identifiable {
        let id: String
        let value: String
        let singleLine: Bool
        init(_ title: String, _ value: String, singleLine: Bool = false) {
            id = title
            self.value = value
            self.singleLine = singleLine
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 36
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(L("Прогресс:"))
                        PieceBar(pieces: pieces, progress: item.progress)
                    }
                    Divider()
                    Text(L("Торрент")).fontWeight(.semibold)
                    fields(statistics, width: width)
                    Divider()
                    Text(L("Информация")).fontWeight(.semibold)
                    fields(metadata, width: width)
                    if let v2 = info.infohash_v2, !v2.isEmpty, v2 != hash {
                        pair(Field(L("Хеш v2"), v2))
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        caption(L("Комментарий"))
                        let comment = nonempty(info.comment)
                        if let url = URL(string: comment), ["https", "http"].contains(url.scheme?.lowercased()),
                           url.host != nil, !comment.contains(where: \.isWhitespace), url.user == nil, url.password == nil {
                            Link(comment, destination: url)
                        } else { Text(comment).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .textSelection(.enabled).font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 11)
            }
        }
    }

    private var statistics: [[Field]] {
        let eta = info.eta ?? item.eta
        let maximum = (info.nb_connections_limit ?? -1) <= 0 ? "∞" : count(info.nb_connections_limit)
        let ratio = info.share_ratio ?? item.ratio
        return [
            [Field(L("Время активности"), L("%@ (раздаётся %@)", duration(info.time_elapsed), duration(info.seeding_time))),
             Field(L("Расчётное время"), eta < 0 || eta >= 8_640_000 ? "∞" : duration(eta)),
             Field(L("Подключения"), L("%@ (%@ макс.)", count(info.nb_connections), maximum))],
            [Field(L("Загружено"), volume(info.total_downloaded ?? item.downloaded, info.total_downloaded_session)),
             Field(L("Отдано"), volume(info.total_uploaded ?? item.uploaded, info.total_uploaded_session)),
             Field(L("Сиды"), "\(count(info.seeds ?? item.seeds)) | \(count(info.seeds_total ?? item.totalSeeds))")],
            [Field(L("Загрузка"), speed(info.dl_speed ?? item.downloadRate, info.dl_speed_avg)),
             Field(L("Отдача"), speed(info.up_speed ?? item.uploadRate, info.up_speed_avg)),
             Field(L("Пиры"), "\(count(info.peers ?? item.peers)) | \(count(info.peers_total ?? item.totalPeers))")],
            [Field(L("Порог загрузки"), limit(info.dl_limit)),
             Field(L("Порог отдачи"), limit(info.up_limit)),
             Field(L("Потрачено"), Display.bytes(info.total_wasted ?? -1))],
            [Field(L("Рейтинг"), ratio < 0 ? "∞" : ratio.formatted(.number.locale(AppLanguage.current.locale).precision(.fractionLength(2)))),
             Field(L("Следующий анонс"), duration(info.reannounce)),
             Field(L("Замечен целиком"), date(info.last_seen))]
        ]
    }

    private var hash: String { info.infohash_v1.flatMap { $0.isEmpty ? nil : $0 } ?? item.id }

    private var metadata: [[Field]] {
        [
            [Field(L("Общий размер"), Display.bytes(info.total_size ?? item.size)),
             Field(L("Добавлен"), date(info.addition_date ?? item.added)),
             Field(L("Создан в"), nonempty(info.created_by), singleLine: true)],
            [Field(L("Части"), L("%@ × %@ (в наличии %@)", count(info.pieces_num), Display.bytes(info.piece_size ?? -1), count(info.pieces_have))),
             Field(L("Завершён"), date(info.completion_date ?? item.completed)),
             Field(L("Дата создания"), date(info.creation_date))],
            [Field(L("Путь сохранения"), info.save_path ?? item.path, singleLine: true), Field(L("Хеш"), hash)]
        ]
    }

    // Each HStack measures the tallest cell in that row. Long strings increase the
    // height of all columns together, leaving room before the next row and divider.
    @ViewBuilder private func fields(_ rows: [[Field]], width: CGFloat) -> some View {
        if width >= 940 {
            let usable = width - 24
            VStack(alignment: .leading, spacing: 4) {
                ForEach(rows.indices, id: \.self) { i in
                    let row = rows[i]
                    HStack(alignment: .top, spacing: 12) {
                        pair(row[0]).frame(width: usable * 0.39)
                        if row.count == 3 {
                            pair(row[1]).frame(width: usable * 0.34)
                            pair(row[2])
                        } else { pair(row[1]) }
                    }
                }
            }
        } else {
            let entries = rows.flatMap { $0 }
            let columns = width >= 748 ? 2 : 1
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(stride(from: 0, to: entries.count, by: columns)), id: \.self) { index in
                    HStack(alignment: .top, spacing: 12) {
                        pair(entries[index])
                        if columns == 2, index + 1 < entries.count { pair(entries[index + 1]) }
                    }
                }
            }
        }
    }

    private func caption(_ title: String) -> some View {
        Text(title + ":").foregroundStyle(.secondary).frame(width: 132, alignment: .trailing)
    }

    private func pair(_ field: Field) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            caption(field.id)
            Text(field.value).lineLimit(field.singleLine ? 1 : nil).help(field.value)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func nonempty(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "—" }
        return value
    }

    private func date(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        return Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(AppLanguage.current.locale))
    }

    private func count(_ value: Int?) -> String {
        guard let value, value >= 0 else { return L("н/д") }
        return value.formatted(.number.locale(AppLanguage.current.locale))
    }

    private func volume(_ total: Int64, _ session: Int64?) -> String {
        L("%@ (%@ за сессию)", Display.bytes(total), Display.bytes(session ?? -1))
    }

    private func speed(_ current: Int64, _ average: Int64?) -> String {
        guard let average, average >= 0 else { return Display.rate(current) }
        return L("%@ (%@ сред.)", Display.rate(current), Display.rate(average))
    }

    private func limit(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return value <= 0 ? "∞" : Display.rate(value)
    }

    private func duration(_ seconds: Int?) -> String {
        guard let s = seconds, s >= 0 else { return "—" }
        if s >= 86400 { return L("%@ д %@ ч", s / 86400, s / 3600 % 24) }
        if s >= 3600 { return L("%@ ч", s / 3600) + (s / 60 % 60 == 0 ? "" : L(" %@ мин", s / 60 % 60)) }
        return s >= 60 ? L("%@ мин %@ с", s / 60, s % 60) : L("%@ с", s)
    }
}

private struct PieceBar: View {
    let pieces: [Int]
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(.secondary.opacity(0.15)))
            guard !pieces.isEmpty else {
                let ratio = min(1, max(0, progress))
                context.fill(Path(CGRect(x: 0, y: 0, width: size.width * ratio, height: size.height)),
                             with: .color(.accentColor))
                return
            }
            // Coalesce adjacent pieces of the same state, even in very large torrents.
            var start = 0
            let scale = size.width / Double(pieces.count)
            for i in 1...pieces.count where i == pieces.count || pieces[i] != pieces[start] {
                let state = pieces[start]
                if state > 0 {
                    let rect = CGRect(x: Double(start) * scale, y: 0, width: Double(i - start) * scale, height: size.height)
                    context.fill(Path(rect), with: .color(state == 2 ? .accentColor : .orange))
                }
                start = i
            }
        }
        .frame(height: 17).clipShape(.rect(cornerRadius: 3))
        .accessibilityLabel(L("Прогресс")).accessibilityValue(Display.percent(progress))
        .help(L("%@ · Оранжевым отмечены части в процессе загрузки", Display.percent(progress)))
    }
}
