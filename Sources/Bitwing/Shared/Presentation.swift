import Foundation
import TorrentKit

enum Display {
    static func bytes(_ value: Int64) -> String {
        if value < 0 { return "—" }
        var amount = Double(value)
        let units = [L("Б"), L("КБ"), L("МБ"), L("ГБ"), L("ТБ"), L("ПБ")]
        var i = 0
        while amount >= 1024 && i < units.count - 1 {
            amount /= 1024
            i += 1
        }
        let digits = i == 0 ? 0 : (amount >= 100 ? 1 : 2)
        return amount.formatted(.number.locale(AppLanguage.current.locale).precision(.fractionLength(0...digits))) + " " + units[i]
    }

    static func ratio(_ value: Double) -> String {
        if value < 0 { return "∞" }
        return value.formatted(.number.locale(AppLanguage.current.locale).precision(.fractionLength(2)))
    }

    static func rate(_ value: Int64) -> String { bytes(value) + L("/с") }

    static func percent(_ value: Double) -> String {
        if value >= 1 { return "100%" }
        let amount = (max(0, value) * 1000).rounded(.down) / 10
        return amount.formatted(.number.locale(AppLanguage.current.locale).precision(.fractionLength(0...1))) + "%"
    }

    static func time(_ seconds: Int) -> String {
        if seconds <= 0 || seconds >= 8_640_000 { return "—" }
        if seconds > 86_400 { return L("%@ д %@ ч", seconds / 86_400, seconds / 3600 % 24) }
        if seconds >= 3600 { return L("%@ ч %@ м", seconds / 3600, seconds / 60 % 60) }
        if seconds >= 60 { return L("%@ мин", seconds / 60) }
        return L("%@ с", seconds)
    }

    static func date(_ seconds: Int, long: Bool = false) -> String {
        guard seconds > 0 else { return "—" }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        return date.formatted(Date.FormatStyle(date: long ? .abbreviated : .numeric, time: long ? .shortened : .omitted).locale(AppLanguage.current.locale))
    }
}

enum Column: String, CaseIterable {
    case name = "Название", queue = "Очередь", size = "Размер", progress = "Прогресс", state = "Состояние"
    case down = "Загрузка", up = "Отдача", ratio = "Рейтинг", added = "Добавлена"
    case seeds = "Сиды", peers = "Пиры", remaining = "Осталось", completed = "Завершена", category = "Категория", tags = "Метки"

    var width: CGFloat {
        switch self {
        case .name: 345
        case .queue: 75
        case .size: 88
        case .progress: 127
        case .state: 123
        case .seeds, .peers, .ratio: 79
        default: 100
        }
    }

    var optional: Bool { [.seeds, .peers, .remaining, .completed, .category, .tags].contains(self) }
    var isText: Bool { [.name, .state, .category, .tags].contains(self) }

    func text(for t: Transfer) -> String {
        switch self {
        case .name: t.name
        case .queue: t.isComplete ? "—" : (t.queuePosition.map(String.init) ?? "—")
        case .state: t.statusText
        case .progress: Display.percent(t.progress)
        case .size: Display.bytes(t.size)
        case .down: t.downloadRate > 0 ? Display.rate(t.downloadRate) : "—"
        case .up: t.uploadRate > 0 ? Display.rate(t.uploadRate) : "—"
        case .ratio: Display.ratio(t.ratio)
        case .seeds: t.totalSeeds < 0 ? "\(t.seeds)" : "\(t.seeds) (\(t.totalSeeds))"
        case .peers: t.totalPeers < 0 ? "\(t.peers)" : "\(t.peers) (\(t.totalPeers))"
        case .remaining: Display.time(t.eta)
        case .added: Display.date(t.added)
        case .completed: Display.date(t.completed)
        case .category: t.category.isEmpty ? "—" : t.category
        case .tags: t.tags.isEmpty ? "—" : t.tags.joined(separator: ", ")
        }
    }
}

struct RowSort: Equatable {
    let column: Column
    let ascending: Bool

    func precedes(_ a: Transfer, _ b: Transfer) -> Bool {
        func compare<T: Comparable>(_ first: T, _ second: T) -> ComparisonResult {
            if first == second { return .orderedSame }
            return first < second ? .orderedAscending : .orderedDescending
        }
        if column == .queue {
            let left = a.isComplete ? nil : a.queuePosition
            let right = b.isComplete ? nil : b.queuePosition
            if (left == nil) != (right == nil) { return left != nil }
        }
        let result: ComparisonResult = switch column {
        case .queue: compare(a.queuePosition ?? 0, b.queuePosition ?? 0)
        case .name: a.name.localizedStandardCompare(b.name)
        case .size: compare(a.size, b.size)
        case .state: a.statusText.localizedStandardCompare(b.statusText)
        case .progress: compare(a.progress, b.progress)
        case .down: compare(a.downloadRate, b.downloadRate)
        case .up: compare(a.uploadRate, b.uploadRate)
        case .ratio: compare(a.ratio, b.ratio)
        case .seeds: compare(a.seeds, b.seeds)
        case .peers: compare(a.peers, b.peers)
        case .remaining: compare(a.eta, b.eta)
        case .added: compare(a.added, b.added)
        case .completed: compare(a.completed, b.completed)
        case .category: a.category.localizedStandardCompare(b.category)
        case .tags: a.tags.joined(separator: ", ").localizedStandardCompare(b.tags.joined(separator: ", "))
        }
        if result == .orderedSame { return a.id < b.id }
        return ascending ? result == .orderedAscending : result == .orderedDescending
    }
}
