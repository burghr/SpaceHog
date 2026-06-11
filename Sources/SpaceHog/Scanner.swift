import Foundation

/// Thread-safe progress shared between scan tasks and the UI timer.
final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var path = ""

    func record(_ currentPath: String?) {
        lock.lock()
        count += 1
        if let currentPath { path = currentPath }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        count = 0
        path = ""
        lock.unlock()
    }

    func snapshot() -> (count: Int, path: String) {
        lock.lock()
        defer { lock.unlock() }
        return (count, path)
    }
}

enum Scanner {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
    ]
    private static let resourceKeyArray = Array(resourceKeys)

    /// Paths that would double-count when starting from the volume root:
    /// /System/Volumes/Data is a firmlink to the whole data volume, and
    /// /.nofollow, /.resolve, and /.vol are synthetic kernel directories that
    /// mirror the entire filesystem under an alternate path prefix.
    private static let skippedPaths: Set<String> = [
        "/System/Volumes/Data",
        "/Volumes",
        "/dev",
        "/.nofollow",
        "/.resolve",
        "/.vol",
    ]

    /// URL.path usually strips the trailing slash from directories, but the
    /// synthetic /.nofollow/ entry keeps it, so normalize before comparing.
    private static func isSkipped(_ url: URL) -> Bool {
        var path = url.path
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return skippedPaths.contains(path)
    }

    /// Scans a tree, fanning out child directories across cores for the top
    /// two levels, then recursing serially below that.
    static func scanNode(at url: URL, depth: Int, counter: ProgressCounter) async -> FileNode? {
        guard !Task.isCancelled else { return nil }
        guard !isSkipped(url) else { return nil }
        guard let values = try? url.resourceValues(forKeys: resourceKeys) else { return nil }
        if values.isSymbolicLink == true { return nil }

        guard values.isDirectory == true else {
            counter.record(nil)
            let size = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
            return FileNode(url: url, isDirectory: false, size: Int64(size))
        }

        counter.record(url.path)
        let node = FileNode(url: url, isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: resourceKeyArray, options: [])) ?? []

        if depth < 2 {
            await withTaskGroup(of: FileNode?.self) { group in
                for child in contents {
                    group.addTask { await scanNode(at: child, depth: depth + 1, counter: counter) }
                }
                for await result in group {
                    if let result { node.add(result) }
                }
            }
        } else {
            for child in contents {
                if let result = scanNodeSync(at: child, counter: counter) {
                    node.add(result)
                }
            }
        }
        node.sortChildrenBySize()
        return node
    }

    private static func scanNodeSync(at url: URL, counter: ProgressCounter) -> FileNode? {
        guard !Task.isCancelled else { return nil }
        guard !isSkipped(url) else { return nil }
        guard let values = try? url.resourceValues(forKeys: resourceKeys) else { return nil }
        if values.isSymbolicLink == true { return nil }

        guard values.isDirectory == true else {
            counter.record(nil)
            let size = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
            return FileNode(url: url, isDirectory: false, size: Int64(size))
        }

        counter.record(url.path)
        let node = FileNode(url: url, isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: resourceKeyArray, options: [])) ?? []
        for child in contents {
            if let result = scanNodeSync(at: child, counter: counter) {
                node.add(result)
            }
        }
        node.sortChildrenBySize()
        return node
    }
}

struct LegendEntry: Identifiable {
    let ext: String
    let size: Int64
    var id: String { ext }
}

enum Legend {
    /// Sums file sizes per extension across the whole tree.
    static func topExtensions(of root: FileNode, limit: Int = 7) -> [LegendEntry] {
        var totals: [String: Int64] = [:]
        var stack = [root]
        while let node = stack.popLast() {
            if node.isDirectory {
                stack.append(contentsOf: node.children)
            } else {
                totals[node.ext, default: 0] += node.size
            }
        }
        return totals
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { LegendEntry(ext: $0.key, size: $0.value) }
    }
}
