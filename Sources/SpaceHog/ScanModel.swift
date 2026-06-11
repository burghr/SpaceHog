import AppKit
import SwiftUI

@MainActor
final class ScanModel: ObservableObject {
    @Published var root: FileNode?
    @Published var zoomRoot: FileNode?
    @Published var selection: FileNode?
    @Published var hoveredNode: FileNode?
    @Published var isScanning = false
    /// Set while a single subtree is being rescanned in place.
    @Published var rescanningNode: FileNode?
    @Published var scannedCount = 0
    @Published var currentPath = ""
    @Published var legend: [LegendEntry] = []
    /// Bumped after tree mutations (trash) to force List/treemap rebuilds,
    /// since FileNode is a plain class SwiftUI cannot diff.
    @Published var refreshTick = 0
    @Published var pendingTrash: FileNode?
    @Published var showTrashConfirm = false
    @Published var lastError: String?

    private var scanTask: Task<Void, Never>?
    private var subtreeTask: Task<Void, Never>?
    private var progressTimer: Timer?
    private let counter = ProgressCounter()

    var treemapRoot: FileNode? { zoomRoot ?? root }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.message = "Choose a folder to scan"
        if panel.runModal() == .OK, let url = panel.url {
            scan(url: url)
        }
    }

    func scan(url: URL) {
        scanTask?.cancel()
        subtreeTask?.cancel()
        rescanningNode = nil
        root = nil
        zoomRoot = nil
        selection = nil
        hoveredNode = nil
        legend = []
        isScanning = true
        counter.reset()
        startProgressTimer()

        let counter = counter
        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let node = await Scanner.scanNode(at: url, depth: 0, counter: counter)
            let legend = node.map { Legend.topExtensions(of: $0) } ?? []
            // A newer scan cancelled this one; its results are stale.
            guard !Task.isCancelled, let self else { return }
            await self.finishScan(url: url, node: node, legend: legend)
        }
    }

    private func finishScan(url: URL, node: FileNode?, legend: [LegendEntry]) {
        stopProgressTimer()
        isScanning = false
        root = node
        zoomRoot = node
        self.legend = legend
        scannedCount = counter.snapshot().count
        if node == nil {
            lastError = "Could not read \(url.path). Check permissions (System Settings > Privacy & Security > Full Disk Access)."
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        subtreeTask?.cancel()
        subtreeTask = nil
        rescanningNode = nil
        stopProgressTimer()
        isScanning = false
    }

    /// Rescans one directory and splices the fresh result into the existing
    /// tree, updating ancestor sizes, sort order, legend, and treemap.
    func rescanFolder(_ node: FileNode) {
        guard node.isDirectory, !isScanning, rescanningNode == nil else { return }
        guard node.parent != nil, node !== root else {
            // The scan root has no parent to splice into; do a full rescan.
            scan(url: node.url)
            return
        }
        rescanningNode = node
        let url = node.url
        let counter = ProgressCounter()
        subtreeTask = Task.detached(priority: .userInitiated) { [weak self] in
            let newNode = await Scanner.scanNode(at: url, depth: 0, counter: counter)
            guard !Task.isCancelled, let self else { return }
            await self.finishSubtreeRescan(old: node, new: newNode)
        }
    }

    private func finishSubtreeRescan(old: FileNode, new: FileNode?) {
        rescanningNode = nil
        guard let new else {
            lastError = "Could not rescan \(old.url.path). The folder may have been moved or deleted."
            return
        }
        guard let parent = old.parent,
              let index = parent.children.firstIndex(where: { $0 === old }) else {
            // The node was trashed while the rescan ran; nothing to splice.
            return
        }
        new.parent = parent
        parent.children[index] = new

        // Propagate the size change and keep every ancestor's children sorted.
        let delta = new.size - old.size
        var ancestor: FileNode? = parent
        while let current = ancestor {
            current.size += delta
            current.sortChildrenBySize()
            ancestor = current.parent
        }

        // Remap any UI state that pointed into the replaced subtree.
        if let selected = selection, selected === old || selected.isDescendant(of: old) {
            selection = new
        }
        if let hovered = hoveredNode, hovered === old || hovered.isDescendant(of: old) {
            hoveredNode = nil
        }
        if let zoom = zoomRoot, zoom === old || zoom.isDescendant(of: old) {
            zoomRoot = new
        }
        if let root {
            legend = Legend.topExtensions(of: root)
        }
        refreshTick += 1
    }

    func zoomOut() {
        guard let zoomRoot, zoomRoot !== root else { return }
        self.zoomRoot = zoomRoot.parent ?? root
    }

    func zoomIn(to node: FileNode) {
        zoomRoot = node.isDirectory ? node : (node.parent ?? root)
        if hoveredNode?.isDescendant(of: zoomRoot ?? node) == false {
            hoveredNode = nil
        }
    }

    func reveal(_ node: FileNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func requestTrash(_ node: FileNode) {
        pendingTrash = node
        showTrashConfirm = true
    }

    func confirmTrash() {
        guard let node = pendingTrash else { return }
        pendingTrash = nil
        do {
            try FileManager.default.trashItem(at: node.url, resultingItemURL: nil)
            if selection === node || selection?.isDescendant(of: node) == true {
                selection = nil
            }
            if hoveredNode === node || hoveredNode?.isDescendant(of: node) == true {
                hoveredNode = nil
            }
            if let zoom = zoomRoot, zoom === node || zoom.isDescendant(of: node) {
                zoomRoot = node.parent ?? root
            }
            node.removeFromParent()
            refreshTick += 1
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self else { return }
            let snapshot = self.counter.snapshot()
            Task { @MainActor in
                self.scannedCount = snapshot.count
                self.currentPath = snapshot.path
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }
}

/// A mounted, user-visible volume offered for whole-disk scanning.
struct VolumeInfo: Identifiable {
    let url: URL
    let name: String
    let totalCapacity: Int64?
    let freeCapacity: Int64?
    let isInternal: Bool

    var id: String { url.path }
    var isStartupDisk: Bool { url.path == "/" }

    static func mounted() -> [VolumeInfo] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeIsInternalKey, .volumeIsBrowsableKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys),
            options: [.skipHiddenVolumes]) ?? []

        var volumes: [VolumeInfo] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.volumeIsBrowsable == true,
                  !url.path.hasPrefix("/System/Volumes") else { continue }
            volumes.append(VolumeInfo(
                url: url,
                name: values.volumeName ?? url.lastPathComponent,
                totalCapacity: values.volumeTotalCapacity.map(Int64.init),
                freeCapacity: values.volumeAvailableCapacityForImportantUsage,
                isInternal: values.volumeIsInternal ?? false
            ))
        }
        return volumes.sorted { a, b in
            if a.isStartupDisk != b.isStartupDisk { return a.isStartupDisk }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

enum Format {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    static func bytes(_ count: Int64) -> String {
        byteFormatter.string(fromByteCount: count)
    }
}
