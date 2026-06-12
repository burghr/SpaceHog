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
    /// Number of directories the scan could not read. When > 0 the reported
    /// total is a lower bound (typically missing Full Disk Access).
    @Published var unreadableCount = 0
    /// Capacity/used/free for the volume the scan root lives on.
    @Published var driveUsage: DriveUsage?
    /// True when the scan root is a whole volume, so its total is comparable to
    /// the drive's used figure.
    @Published var scanRootIsVolume = false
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
        unreadableCount = 0
        counter.reset()
        driveUsage = DriveUsage.forURL(url)
        scanRootIsVolume = DriveUsage.isVolumeRoot(url)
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
        let snapshot = counter.snapshot()
        scannedCount = snapshot.count
        unreadableCount = snapshot.unreadable
        driveUsage = DriveUsage.forURL(url)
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
                self.unreadableCount = snapshot.unreadable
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

/// Capacity figures for the volume a scanned path lives on, used to show real
/// disk usage independent of (and as a sanity check against) the file walk.
struct DriveUsage {
    let name: String
    let total: Int64
    /// Free space as the OS reports it for "important usage" (what Finder shows),
    /// which already accounts for purgeable space.
    let free: Int64

    var used: Int64 { max(0, total - free) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func forURL(_ url: URL) -> DriveUsage? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return nil }
        let free = values.volumeAvailableCapacityForImportantUsage
            ?? Int64(values.volumeAvailableCapacity ?? 0)
        return DriveUsage(
            name: values.volumeName ?? url.lastPathComponent,
            total: Int64(total),
            free: free
        )
    }

    /// True when the URL is the mount point of its volume (e.g. "/" or a
    /// /Volumes/Disk root), so a full-tree scan is comparable to `used`.
    static func isVolumeRoot(_ url: URL) -> Bool {
        guard let volumeURL = try? url.resourceValues(forKeys: [.volumeURLKey]).volume
        else { return false }
        return volumeURL.standardizedFileURL == url.standardizedFileURL
    }
}

/// Best-effort Full Disk Access detection. macOS exposes no API for this, so we
/// probe a few TCC-protected locations; reading any of them means access is
/// granted. These reads fail silently (no user prompt) when it is not.
enum FullDiskAccess {
    static var isGranted: Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let probes = [
            home.appendingPathComponent("Library/Safari"),
            home.appendingPathComponent("Library/Mail"),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
        ]
        for url in probes {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if (try? fm.contentsOfDirectory(atPath: url.path)) != nil { return true }
            } else if let handle = try? FileHandle(forReadingFrom: url) {
                try? handle.close()
                return true
            }
        }
        return false
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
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
