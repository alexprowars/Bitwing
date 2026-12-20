import SwiftUI
import AppKit
import TorrentKit

struct SearchResultsTable: View {
    let store: Store
    @Bindable var tab: SearchTab
    let busy: Bool
    let hasSources: Bool
    let manage: () -> Void

    var body: some View {
        let rows = tab.filter.rows(tab.hits).sorted(using: tab.sort + [KeyPathComparator(\.title, comparator: .localizedStandard)])
        let selected = match(tab.selection, in: rows)
        VStack(spacing: 0) {
            Table(rows, children: \.alternatives, selection: $tab.selection, sortOrder: $tab.sort) {
                TableColumn(L("Название"), value: \.title) { row in
                    HStack(spacing: 6) {
                        if let members = row.alternatives {
                            Text(String(members.count)).font(.caption.bold()).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(.quaternary, in: .capsule)
                        }
                        Text(row.title).lineLimit(1).truncationMode(.middle)
                    }.help(row.title)
                }.width(min: 200, ideal: 410)
                TableColumn(L("Размер"), value: \.bytes) { row in
                    Text(Display.bytes(row.bytes)).monospacedDigit()
                }.width(min: 72, ideal: 98)
                TableColumn(L("Сиды"), value: \.seeds) { row in
                    Text(number(row.seeds)).monospacedDigit().foregroundStyle(row.seeds > 0 ? Color.green : .secondary)
                }.width(min: 42, ideal: 60)
                TableColumn(L("Личи"), value: \.leeches) { row in
                    Text(number(row.leeches)).monospacedDigit()
                }.width(min: 42, ideal: 60)
                TableColumn(L("Источник"), value: \.engine) { row in
                    Text(row.engine).lineLimit(1).help(row.engine)
                }.width(min: 80, ideal: 135)
                TableColumn(L("Опубликовано"), value: \.published) { row in
                    Text(Display.date(row.published)).help(Display.date(row.published, long: true))
                }.width(min: 88, ideal: 117)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: !rows.isEmpty))
            .contextMenu(forSelectionType: SearchRow.ID.self) { ids in
                if let hit = match(ids.first, in: rows) {
                    Button(L("Добавить раздачу…"), systemImage: "plus.circle") { add(hit) }.disabled(!canAdd(hit))
                    Button(L("Открыть страницу"), systemImage: "safari") { open(hit) }.disabled(hit.page == nil)
                }
            } primaryAction: { ids in
                if let hit = match(ids.first, in: rows), canAdd(hit) { add(hit) }
            }
            .overlay {
                if rows.isEmpty { empty }
            }
            Divider()
            HStack(spacing: 12) {
                if tab.running || busy { ProgressView().controlSize(.small) }
                if tab.stopped { Text(L("Поиск остановлен")).foregroundStyle(.secondary) }
                Text(L("Показано %@ из %@", rows.count, tab.hits.count))
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 3)
                Button(L("Открыть страницу"), systemImage: "safari") {
                    if let selected { open(selected) }
                }.disabled(selected?.page == nil).buttonStyle(.glass)
                Button(L("Добавить…"), systemImage: "plus") {
                    if let selected { add(selected) }
                }.disabled(!canAdd(selected)).buttonStyle(.glassProminent)
            }.frame(height: 48).padding(.horizontal, 14).background(.bar)
        }
    }

    @ViewBuilder private var empty: some View {
        if tab.running || (busy && tab.submitted.isEmpty) {
            ProgressView(tab.running ? L("Идёт поиск…") : L("Получение источников…"))
        } else if !tab.filter.valid {
            ContentUnavailableView(L("Проверьте границы размера и число сидов."), systemImage: "slider.horizontal.3")
        } else if !tab.hits.isEmpty {
            ContentUnavailableView {
                Label(L("Нет совпадений"), systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button(L("Сбросить фильтры")) { tab.filter = SearchFilter() }
            }
        } else if !hasSources {
            ContentUnavailableView {
                Label(L("Выберите источники поиска"), systemImage: "puzzlepiece.extension")
            } description: {
                Text(L("Проверьте категорию и включённые источники."))
            } actions: {
                Button(L("Поисковые плагины…"), action: manage)
            }
        } else if tab.submitted.isEmpty {
            ContentUnavailableView {
                Label(L("Поиск раздач"), systemImage: "magnifyingglass")
            } description: {
                Text(L("Введите название и нажмите Return. Для другого запроса откройте вкладку с помощью ⌘T."))
            }
        } else {
            ContentUnavailableView(tab.stopped ? L("Поиск остановлен") : L("Ничего не найдено"),
                                   systemImage: "magnifyingglass")
        }
    }

    private func number(_ count: Int) -> String { count < 0 ? "—" : String(count) }
    private func match(_ id: SearchRow.ID?, in rows: [SearchRow]) -> SearchHit? {
        guard let id else { return nil }
        for row in rows {
            if row.id == id { return row.hit }
            if let item = row.alternatives?.first(where: { $0.id == id }) { return item.hit }
        }
        return nil
    }
    private func canAdd(_ hit: SearchHit?) -> Bool {
        guard let hit else { return false }
        return hit.link != .unavailable && !store.working && store.sheet == nil
    }
    private func add(_ hit: SearchHit) { store.preview(hit, on: tab.catalog.server) }
    private func open(_ hit: SearchHit) { if let page = hit.page { NSWorkspace.shared.open(page) } }
}
