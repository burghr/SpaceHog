import Foundation

/// One file or directory in the scanned tree. Directory sizes are the sum of
/// their children's allocated sizes.
final class FileNode: Identifiable, @unchecked Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    /// Lowercased path extension, empty for directories and extensionless files.
    let ext: String
    var size: Int64
    var children: [FileNode] = []
    weak var parent: FileNode?

    init(url: URL, isDirectory: Bool, size: Int64 = 0) {
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = isDirectory
        self.ext = isDirectory ? "" : url.pathExtension.lowercased()
        self.size = size
    }

    /// Children for OutlineGroup; nil for files so they get no disclosure arrow.
    var outlineChildren: [FileNode]? {
        isDirectory && !children.isEmpty ? children : nil
    }

    func add(_ child: FileNode) {
        child.parent = self
        children.append(child)
        size += child.size
    }

    func sortChildrenBySize() {
        children.sort { $0.size > $1.size }
    }

    /// Detaches this node and subtracts its size from every ancestor.
    func removeFromParent() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        var ancestor: FileNode? = parent
        while let node = ancestor {
            node.size -= size
            ancestor = node.parent
        }
        self.parent = nil
    }

    func isDescendant(of other: FileNode) -> Bool {
        var ancestor = parent
        while let node = ancestor {
            if node === other { return true }
            ancestor = node.parent
        }
        return false
    }
}

extension FileNode: Hashable {
    static func == (lhs: FileNode, rhs: FileNode) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
