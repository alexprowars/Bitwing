import Foundation

package struct FeedArticle: Decodable, Identifiable, Sendable {
    package let id: String
    package let title, author, date, torrentURL, link: String?
    package let isRead: Bool?
    package var source: Source? {
        guard let torrentURL, !torrentURL.isEmpty else { return nil }
        return try? .link(torrentURL)
    }
    package var page: URL? { SearchLink.descriptionURL(link) }
}

package struct FeedItem: Identifiable, Sendable {
    package var id: String { path }
    package let path, name: String
    package let url: String?
    package let interval: Int
    package let articles: [FeedArticle]
    package let failed, loading: Bool
    package var unread: Int { articles.count { $0.isRead != true } }

    private struct Feed: Decodable {
        let url: String
        let refreshInterval: Int?
        let articles: [FeedArticle]?
        let hasError, isLoading: Bool?
    }

    static func parse(_ data: Data) throws -> [FeedItem] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClientError.response
        }
        var result = [FeedItem]()
        func append(_ items: [String: Any], parent: String, depth: Int) throws {
            guard depth < 100 else { throw ClientError.response }
            for name in items.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                guard let object = items[name] as? [String: Any] else { throw ClientError.response }
                let path = parent.isEmpty ? name : parent + "\\" + name
                if object["url"] is String {
                    let bytes = try JSONSerialization.data(withJSONObject: object)
                    let feed = try JSONDecoder().decode(Feed.self, from: bytes)
                    result.append(
                        .init(
                            path: path, name: name, url: feed.url, interval: feed.refreshInterval ?? 0,
                            articles: feed.articles ?? [], failed: feed.hasError == true, loading: feed.isLoading == true
                        ))
                } else {
                    result.append(
                        .init(path: path, name: name, url: nil, interval: 0, articles: [], failed: false, loading: false)
                    )
                    try append(object, parent: path, depth: depth + 1)
                }
            }
        }
        try append(root, parent: "", depth: 0)
        return result
    }
}

package struct RSSRule: Sendable, Identifiable, Equatable {
    package var id: String { name }
    package var name = ""
    package var enabled = false
    package var include = ""
    package var exclude = ""
    package var regex = false
    package var episodes = ""
    package var smart = false
    package var ignoreDays = 0
    package var priority = 0
    package var feeds = Set<String>()
    package var category = ""
    package var tags = ""
    package var path = ""
    package var stopped: Bool?
    package var automatic: Bool?
    // Preserve match history, SSL settings and torrent parameters not exposed by the editor.
    private var original: Data?
    package init() {}

    static func parse(_ data: Data) throws -> [RSSRule] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            throw ClientError.response
        }
        return try root.map { name, obj in
            var rule = RSSRule()
            rule.original = try JSONSerialization.data(withJSONObject: obj, options: .sortedKeys)
            rule.name = name
            rule.enabled = obj["enabled"] as? Bool ?? true
            rule.include = obj["mustContain"] as? String ?? ""
            rule.exclude = obj["mustNotContain"] as? String ?? ""
            rule.regex = obj["useRegex"] as? Bool ?? false
            rule.episodes = obj["episodeFilter"] as? String ?? ""
            rule.smart = obj["smartFilter"] as? Bool ?? false
            rule.ignoreDays = obj["ignoreDays"] as? Int ?? 0
            rule.priority = obj["priority"] as? Int ?? 0
            rule.feeds = Set(obj["affectedFeeds"] as? [String] ?? [])
            let params = obj["torrentParams"] as? [String: Any] ?? [:]
            rule.category = params["category"] as? String ?? obj["assignedCategory"] as? String ?? ""
            rule.tags = (params["tags"] as? [String] ?? []).joined(separator: ", ")
            rule.path = params["save_path"] as? String ?? obj["savePath"] as? String ?? ""
            rule.stopped = params["stopped"] as? Bool ?? obj["addPaused"] as? Bool
            rule.automatic = params["use_auto_tmm"] as? Bool
            return rule
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func definition() throws -> String {
        guard TransferCommand.validName(name), !feeds.isEmpty, ignoreDays >= 0 else { throw OptionError.name }
        var obj: [String: Any] = [:]
        if let original {
            guard let stored = try JSONSerialization.jsonObject(with: original) as? [String: Any] else {
                throw ClientError.response
            }
            obj = stored
        }
        obj["enabled"] = enabled
        obj["mustContain"] = include
        obj["mustNotContain"] = exclude
        obj["useRegex"] = regex
        obj["episodeFilter"] = episodes
        obj["smartFilter"] = smart
        obj["ignoreDays"] = ignoreDays
        obj["priority"] = priority
        obj["affectedFeeds"] = feeds.sorted()
        var params = obj["torrentParams"] as? [String: Any] ?? [:]
        params["category"] = category
        params["tags"] = try tagList(tags)
        params["save_path"] = path
        params["stopped"] = stopped
        params["use_auto_tmm"] = automatic
        obj["torrentParams"] = params
        obj["savePath"] = path
        obj["assignedCategory"] = category
        obj["addPaused"] = stopped
        return try String(decoding: JSONSerialization.data(withJSONObject: obj), as: UTF8.self)
    }
}

package enum FeedChange: Sendable {
    case folder(String), feed(String, String, Int), url(String, String), interval(String, Int)
    case remove(String), move(String, String), read(String, String?), refresh(String)
}

extension API {
    package func rssItems() async throws -> [FeedItem] {
        try FeedItem.parse(await send(request("rss/items", query: [.init(name: "withData", value: "true")])))
    }

    package func changeFeed(_ change: FeedChange) async throws {
        func checked(_ path: String) throws -> String {
            guard TransferCommand.validName(path), !path.components(separatedBy: "\\").contains("") else {
                throw OptionError.name
            }
            return path
        }
        func url(_ input: String) throws -> String {
            guard SearchLink.web(input) != nil else { throw ClientError.address }
            return input
        }
        switch change {
        case .folder(let path): try await catalogPost("rss/addFolder", [("path", try checked(path))])
        case .feed(let path, let link, let seconds):
            try await catalogPost(
                "rss/addFeed",
                [("path", try checked(path)), ("url", try url(link)), ("refreshInterval", String(seconds))])
        case .url(let path, let link):
            try await catalogPost("rss/setFeedURL", [("path", try checked(path)), ("url", try url(link))])
        case .interval(let path, let seconds):
            try await catalogPost(
                "rss/setFeedRefreshInterval", [("path", try checked(path)), ("refreshInterval", String(seconds))])
        case .remove(let path): try await catalogPost("rss/removeItem", [("path", try checked(path))])
        case .move(let path, let target):
            try await catalogPost("rss/moveItem", [("itemPath", try checked(path)), ("destPath", try checked(target))])
        case .read(let path, let id):
            var fields = [("itemPath", try checked(path))]
            if let id {
                guard !id.isEmpty else { throw ClientError.selection }
                fields.append(("articleId", id))
            }
            try await catalogPost("rss/markAsRead", fields)
        case .refresh(let path): try await catalogPost("rss/refreshItem", [("itemPath", try checked(path))])
        }
    }

    package func rssRules() async throws -> [RSSRule] {
        try RSSRule.parse(await send(request("rss/rules")))
    }

    package func saveRule(_ rule: RSSRule, previous: RSSRule?) async throws {
        let definition = try rule.definition()
        guard previous == nil || rule.name == previous?.name,
            try await rssRules().first(where: { $0.name == rule.name }) == previous
        else { throw OptionError.conflict }
        try Task.checkCancellation()
        try await catalogPost("rss/setRule", [("ruleName", rule.name), ("ruleDef", definition)])
    }

    package func removeRule(_ name: String) async throws {
        try await catalogPost("rss/removeRule", [("ruleName", name)])
    }

    package func nameRule(_ name: String, new: String, clone: Bool) async throws {
        guard TransferCommand.validName(new), !(try await rssRules()).contains(where: { $0.name == new }) else {
            throw OptionError.conflict
        }
        try await catalogPost(
            clone ? "rss/cloneRule" : "rss/renameRule",
            [(clone ? "sourceName" : "ruleName", name), (clone ? "cloneName" : "newRuleName", new)])
    }

    package func matching(_ name: String) async throws -> [String: [String]] {
        try await fetch("rss/matchingArticles", .init(name: "ruleName", value: name))
    }

    package func setRSS(processing: Bool, downloading: Bool, previous: ServerPreferences) async throws
        -> ServerPreferences
    {
        var draft = PreferenceDraft(previous)
        draft.set("rss_processing_enabled", String(processing))
        draft.set("rss_auto_downloading_enabled", String(downloading))
        return try await apply(draft)
    }

    package func exportRules() async throws -> Data {
        let data = try await send(request("rss/exportRules"))
        _ = try RSSRule.parse(data)
        return data
    }

    package func importRules(_ data: Data) async throws {
        guard let rules = try? RSSRule.parse(data), !rules.isEmpty else { throw ClientError.response }
        _ = try await send(multipart("rss/importRules", file: data))
    }
}
