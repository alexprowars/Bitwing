import Foundation

package struct FileNode: Identifiable, Sendable {
    package let id: String
    package let name, path: String
    package let size, remaining: Int64
    package let progress, availability: Double
    package let priority: Int
    package let index: Int?
    package let children: [FileNode]?
    package let enabled: Int
    package let count: Int

    private init(file: ContentFile, name: String) {
        id = "file:\(file.index)"
        path = file.name
        self.name = name
        size = max(file.size, 0)
        progress = min(1, max(0, file.progress))
        remaining = progress == 0 ? size : Int64((Double(size) * (1 - progress)).rounded())
        availability = file.availability ?? -1
        priority = file.priority
        index = file.index
        children = nil
        enabled = file.priority == 0 ? 0 : 1
        count = 1
    }

    private init(folder: String, path: String, children: [FileNode]) {
        id = "folder:" + path
        name = folder
        self.path = path
        self.children = children
        index = nil
        count = children.reduce(0) { $0 + $1.count }
        enabled = children.reduce(0) { $0 + $1.enabled }
        size = children.reduce(0) { $0 + $1.size }
        remaining = children.reduce(0) { $0 + $1.remaining }
        progress = size > 0 ? 1 - Double(remaining) / Double(size) : (children.map(\.progress).min() ?? 0)
        let first = children.first?.priority ?? -1
        priority = children.allSatisfy { $0.priority == first } ? first : -1
        if size > 0, children.allSatisfy({ $0.availability >= 0 }) {
            availability = children.reduce(0) { $0 + Double($1.size) * $1.availability } / Double(size)
        } else { availability = -1 }
    }

    package static func tree(_ files: [ContentFile], sortedBy sort: [KeyPathComparator<FileNode>]) -> [FileNode] {
        typealias Entry = (file: ContentFile, path: ArraySlice<Substring>)
        func build(_ entries: [Entry], parent: String) -> [FileNode] {
            var nodes = [FileNode]()
            var folders: [String: [Entry]] = [:]
            for (file, path) in entries {
                let name = path.first.map(String.init) ?? file.name
                if path.count > 1 {
                    folders[name, default: []].append((file, path.dropFirst()))
                } else {
                    nodes.append(FileNode(file: file, name: name))
                }
            }
            for (name, children) in folders {
                let path = parent + name
                nodes.append(FileNode(folder: name, path: path, children: build(children, parent: path + "/")))
            }
            return nodes.sorted(using: sort + [KeyPathComparator(\.name, comparator: .localizedStandard)])
        }
        let entries = files.map { ($0, $0.name.split(separator: "/", maxSplits: 64)[...]) }
        return build(entries, parent: "")
    }

    // Only leaf indexes supplied by the server are allowed in filePrio, never visual row numbers.
    package static func indices(in nodes: [FileNode], selected: Set<String>) -> Set<Int> {
        var result = Set<Int>()
        func collect(_ nodes: [FileNode], all: Bool) {
            for node in nodes {
                let include = all || selected.contains(node.id)
                if let index = node.index, include { result.insert(index) }
                if let children = node.children { collect(children, all: include) }
            }
        }
        collect(nodes, all: false)
        return result
    }
}
