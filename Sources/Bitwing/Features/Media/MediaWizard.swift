import SwiftUI
import TorrentKit

struct MediaWizard: View {
    @Bindable var model: MediaFlow
    let adding: Bool
    let cancel: () -> Void
    let finish: ([UUID: MediaPlan]) -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                SheetHeader(title: L("Имена для Jellyfin"), icon: "film.stack")
                if model.busy { ProgressView().controlSize(.small) }
                Spacer()
                if let work = model.current {
                    Text(work.input.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Text("\(model.position + 1) / \(model.works.count)").monospacedDigit()
                }
            }
            Divider()
            Group {
                switch model.step {
                case .search: search
                case .mapping: mapping
                case .review: review
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .disabled(model.busy)
            if let error = model.error {
                HStack {
                    ErrorText(message: error)
                    Spacer()
                    if model.step != .review { Button(L("Повторить")) { model.refresh() }.disabled(model.busy) }
                }
            }
            Divider()
            footer
        }
        .padding(22)
        .frame(width: min(940, max(780, (NSScreen.main?.visibleFrame.width ?? 1100) - 100)),
               height: min(665, max(465, (NSScreen.main?.visibleFrame.height ?? 860) - 145)))
        .task(id: model.request) { [request = model.request] in await model.run(request) }
        .interactiveDismissDisabled()
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let work = model.current {
                Text(L("Выберите произведение для файлов (%@)", work.group.videos.count)).font(.headline)
                if let file = work.group.videos.first {
                    Text(file.file.name).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
            }
            HStack {
                Picker(L("Тип"), selection: $model.kind) {
                    ForEach(MediaKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 192)
                    .onChange(of: model.kind) { _, value in
                        if !model.busy && model.step == .search && model.results.first?.kind != value { model.search() }
                    }
                TextField(L("Название или #ID TMDB"), text: $model.query)
                    .textFieldStyle(.roundedBorder).onSubmit { model.search() }
                Button(L("Найти"), systemImage: "magnifyingglass") { model.search() }
                    .disabled(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.controlSize(.large)
            List(model.results) { title in
                Button { model.choose(title) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: title.kind == .movie ? "film" : "tv").font(.title2).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title.displayName).font(.headline)
                            if !title.overview.isEmpty { Text(title.overview).font(.callout).lineLimit(2) }
                        }
                        Spacer()
                        Text(verbatim: "TMDB \(title.id)").monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.listStyle(.inset(alternatesRowBackgrounds: true))
            Text(L("Поиск по названию выполняется в TMDB. Проверьте год и выберите нужную запись."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var mapping: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = model.selected {
                HStack {
                    Text(title.displayName).font(.title3.bold()).lineLimit(1)
                    Text(verbatim: "TMDB \(title.id)").foregroundStyle(.secondary)
                    Spacer()
                    if title.kind == .tv {
                        Menu(L("Назначить сезон")) {
                            Section(L("Для файлов без сезона")) {
                                seasonChoices { model.assign(season: $0, missingOnly: true) }
                            }
                            Section(L("Для всех файлов")) {
                                seasonChoices { model.assign(season: $0) }
                            }
                        }.fixedSize()
                    }
                    Button(L("Выбрать все")) { for i in model.videos.indices { model.videos[i].included = true } }
                    Button(L("Снять выбор")) { for i in model.videos.indices { model.videos[i].included = false } }
                }
                Text(L("Отметки управляют только переименованием. Файлы с неоднозначной нумерацией проверьте вручную."))
                    .font(.callout).foregroundStyle(.secondary)
                List($model.videos) { video in
                    videoRow(video, show: title.kind == .tv)
                }.listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
    }

    private func seasonChoices(_ action: @escaping (Int) -> Void) -> some View {
        ForEach(model.seasons) { season in
            Button(L("Сезон %@ · %@ серий", season.seasonNumber, season.episodeCount) + " · TMDB \(season.id)") {
                action(season.seasonNumber)
            }
        }
    }

    private func number(_ label: String, _ binding: Binding<Int?>) -> some View {
        TextField(label, text: Binding(get: { binding.wrappedValue.map(String.init) ?? "" }, set: {
            binding.wrappedValue = Int($0.filter(\.isNumber).prefix(4))
        })).frame(width: 55).textFieldStyle(.roundedBorder).accessibilityLabel(label)
    }

    private func videoRow(_ binding: Binding<MediaVideo>, show: Bool) -> some View {
        let video = binding.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(video.file.name, isOn: binding.included).labelsHidden().toggleStyle(.checkbox)
                if video.uncertain {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        .help(L("Проверьте соответствие вручную."))
                }
                Text(video.file.name).lineLimit(2).truncationMode(.middle).help(video.file.name)
                Spacer()
                if show {
                    if let absolute = video.absolute { Text(verbatim: "№ \(absolute)").foregroundStyle(.secondary) }
                    Menu(video.season.map { L("Сезон %@", $0) } ?? L("Сезон")) {
                        seasonChoices { model.assign(season: $0, to: video.id) }
                        if !video.directory.isEmpty {
                            Section(L("Для этой папки")) {
                                seasonChoices { model.assign(season: $0, directory: video.directory) }
                            }
                        }
                    }.frame(width: 114)
                    number(L("Серия"), binding.episode)
                    Text("–").foregroundStyle(.secondary)
                    number(L("До"), binding.episodeEnd)
                }
            }
            if video.included {
                if let changes = try? model.mapping(for: video) {
                    ForEach(changes) { change in
                        output(change).padding(.leading, 25)
                    }
                } else {
                    Text(L("Проверьте сезон и номер серии.")).foregroundStyle(.orange).font(.caption)
                }
            }
        }.padding(.vertical, 5)
    }

    private func output(_ change: MediaChange) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(change.path, systemImage: change.changed ? "arrow.turn.down.right" : "checkmark")
                .foregroundStyle(change.changed ? Color.accentColor : Color.secondary)
                .textSelection(.enabled).font(.callout)
            if let season = change.seasonID {
                Text(L("ID сезона %@ · ID серий %@", season, change.episodeIDs.map(String.init).joined(separator: ", ")))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var review: some View {
        if model.works.isEmpty {
            ContentUnavailableView(L("Нет подходящих видео"), systemImage: "film",
                                   description: Text(L("Для мастера нужен список выбранных фильмов или серий.")))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Изменится файлов — %@", model.changeCount)).font(.headline)
                if adding && model.changeCount > 0 {
                    Text(L("Раздачи с новыми именами будут добавлены остановленными. После проверки путей применим выбранный режим запуска."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                List {
                    ForEach(model.works.indices, id: \.self) { i in
                        let work = model.works[i]
                        let changes = model.choices[i] ?? []
                        Section {
                            if changes.isEmpty {
                                Text(L("Без изменений")).foregroundStyle(.secondary)
                            }
                            ForEach(changes) { change in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(change.file.name).font(.callout).textSelection(.enabled)
                                    output(change)
                                }.padding(.vertical, 4)
                            }
                        } header: {
                            Text(work.input.name + (changes.first.map { " · TMDB \($0.titleID)" } ?? ""))
                        }
                    }
                }
                Text(L("Неотмеченные файлы и дополнительные материалы сохранят свои имена."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button(L("Отмена"), action: cancel).keyboardShortcut(.cancelAction)
            if model.step == .mapping || model.position > 0 {
                Button(L("Назад")) { model.back() }.disabled(model.busy)
            }
            Spacer()
            if adding && model.step != .review {
                Button(L("Добавить без переименования")) { finish([:]) }
            }
            if model.step == .review {
                Button(adding ? L("Добавить") : L("Применить изменения")) { finish(model.plans) }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .disabled(model.busy || (!adding && model.changeCount == 0))
            } else {
                if model.current != nil {
                    Button(L("Пропустить")) { model.advance(skip: true) }.disabled(model.busy)
                }
                if model.step == .mapping {
                    Button(L("Далее")) { model.advance(skip: false) }
                        .buttonStyle(.glassProminent).disabled(model.busy || model.selectedCount == 0)
                }
            }
        }.controlSize(.large)
    }
}
