import AppKit
import SwiftUI

struct ContentView: View {
    @StateObject private var model = ScanModel()
    @State private var volumes: [VolumeInfo] = []
    @State private var hasFullDiskAccess = true

    var body: some View {
        ZStack {
            if model.isScanning {
                scanningView
            } else if let root = model.root {
                browser(root: root)
            } else {
                welcomeView
            }
        }
        .frame(minWidth: 980, minHeight: 620)
        .toolbar { toolbar }
        .navigationTitle("SpaceHog")
        .navigationSubtitle(model.root?.url.path ?? "")
        .alert(
            "Move to Trash?",
            isPresented: $model.showTrashConfirm,
            presenting: model.pendingTrash
        ) { _ in
            Button("Move to Trash", role: .destructive) { model.confirmTrash() }
            Button("Cancel", role: .cancel) { model.pendingTrash = nil }
        } message: { node in
            Text("\u{201C}\(node.name)\u{201D} (\(Format.bytes(node.size))) will be moved to the Trash.")
        }
        .alert("Error", isPresented: errorBinding) {
            Button("OK") {}
        } message: {
            Text(model.lastError ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                model.chooseFolder()
            } label: {
                Label("Open Folder", systemImage: "folder.badge.plus")
            }
            .keyboardShortcut("o", modifiers: .command)
            .help("Choose a folder to scan (Cmd-O)")
        }
        ToolbarItemGroup {
            if model.isScanning {
                Button("Cancel") { model.cancelScan() }
            } else if let root = model.root {
                if let rescanning = model.rescanningNode {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Rescanning \u{201C}\(rescanning.name)\u{201D}…")
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    model.zoomOut()
                } label: {
                    Label("Zoom Out", systemImage: "arrow.up.backward.and.arrow.down.forward")
                }
                .disabled(model.zoomRoot === root)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Zoom the treemap out one level (Cmd-Up)")

                Button {
                    model.scan(url: root.url)
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: .command)
                .help("Scan the folder again (Cmd-R)")
            }
        }
    }

    // MARK: - Screens

    private var welcomeView: some View {
        VStack(spacing: 16) {
            Image(systemName: "internaldrive.fill")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("SpaceHog")
                .font(.largeTitle.bold())
            Text("See what is eating your disk.")
                .foregroundStyle(.secondary)
            if !hasFullDiskAccess {
                fullDiskAccessNotice
            }
            VStack(spacing: 8) {
                ForEach(volumes) { volume in
                    volumeButton(volume)
                }
                Button("Choose Folder…") { model.chooseFolder() }
                    .controlSize(.large)
                    .padding(.top, 4)
            }
            .padding(.top, 8)
            if hasFullDiskAccess {
                Text("Tip: scanning a whole disk or your home folder may trigger macOS privacy prompts.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(40)
        .onAppear {
            volumes = VolumeInfo.mounted()
            hasFullDiskAccess = FullDiskAccess.isGranted
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = FullDiskAccess.isGranted
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            volumes = VolumeInfo.mounted()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            volumes = VolumeInfo.mounted()
        }
    }

    private var fullDiskAccessNotice: some View {
        VStack(spacing: 6) {
            Label("Full Disk Access not granted", systemImage: "lock.shield")
                .font(.callout.weight(.semibold))
            Text("Without it SpaceHog only sees part of your disk — folders it can't read count as 0. Grant access, then come back and scan.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Grant Full Disk Access…") { FullDiskAccess.openSettings() }
                .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 360)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    @ViewBuilder
    private func volumeButton(_ volume: VolumeInfo) -> some View {
        let button = Button {
            model.scan(url: volume.url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: volume.isInternal ? "internaldrive" : "externaldrive")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(volume.isStartupDisk ? "\(volume.name) (Startup Disk)" : volume.name)
                    if let capacity = capacityText(volume) {
                        Text(capacity)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .frame(width: 340)
        }
        .controlSize(.large)

        if volume.isStartupDisk {
            button
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        } else {
            button
                .buttonStyle(.bordered)
        }
    }

    private func capacityText(_ volume: VolumeInfo) -> String? {
        guard let total = volume.totalCapacity else { return nil }
        var text = "\(Format.bytes(total)) total"
        if let free = volume.freeCapacity {
            text += ", \(Format.bytes(free)) free"
        }
        return text
    }

    private var scanningView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Scanning… \(model.scannedCount.formatted()) items")
                .font(.title3)
                .monospacedDigit()
            Text(model.currentPath)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
            Button("Cancel") { model.cancelScan() }
        }
        .padding(40)
    }

    private func browser(root: FileNode) -> some View {
        VStack(spacing: 0) {
            HSplitView {
                sidebar(root: root)
                    .frame(minWidth: 360, idealWidth: 440)
                TreemapView(model: model, root: model.treemapRoot ?? root)
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            statusBar(root: root)
        }
    }

    // MARK: - Sidebar

    private func sidebar(root: FileNode) -> some View {
        VStack(spacing: 0) {
            if let usage = model.driveUsage {
                DriveUsageBar(
                    usage: usage,
                    scanned: root.size,
                    showScanned: model.scanRootIsVolume
                )
                Divider()
            }
            if model.unreadableCount > 0 {
                unreadableBanner
                Divider()
            }
            List(selection: $model.selection) {
                OutlineGroup(root.children, children: \.outlineChildren) { node in
                    row(node)
                }
            }
            .listStyle(.inset)
            // FileNode is a plain class; re-id the list after mutations so rows refresh.
            .id(model.refreshTick)
        }
    }

    private var unreadableBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.secondary)
            Text("\(model.unreadableCount.formatted()) folders couldn't be read and count as 0 — root-owned system data that needs sudo, or files in use.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !hasFullDiskAccess {
                Button("Open Settings") { FullDiskAccess.openSettings() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04))
    }

    private func row(_ node: FileNode) -> some View {
        HStack(spacing: 6) {
            Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                .font(.system(size: 11))
                .foregroundStyle(node.isDirectory ? Color.accentColor : Color.secondary)
            Text(node.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            SizeBarView(fraction: fraction(of: node))
            Text(Format.bytes(node.size))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .trailing)
            Text(percentText(of: node))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .frame(width: 50, alignment: .trailing)
        }
        .tag(node)
        .contextMenu {
            Button("Reveal in Finder") { model.reveal(node) }
            Button("Show in Treemap") { model.zoomIn(to: node) }
            if node.isDirectory {
                Button("Rescan This Folder") { model.rescanFolder(node) }
                    .disabled(model.rescanningNode != nil)
            }
            Divider()
            Button("Move to Trash", role: .destructive) { model.requestTrash(node) }
        }
    }

    private func fraction(of node: FileNode) -> Double {
        guard let parent = node.parent, parent.size > 0 else { return 1 }
        return Double(node.size) / Double(parent.size)
    }

    private func percentText(of node: FileNode) -> String {
        String(format: "%.1f%%", fraction(of: node) * 100)
    }

    // MARK: - Status bar

    private func statusBar(root: FileNode) -> some View {
        HStack(spacing: 12) {
            if let node = model.hoveredNode ?? model.selection {
                Text(node.url.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Format.bytes(node.size))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text("\(Format.bytes(root.size)) total · \(model.scannedCount.formatted()) items")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            legendView
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var legendView: some View {
        HStack(spacing: 10) {
            ForEach(model.legend) { entry in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Palette.legendColor(entry.ext))
                        .frame(width: 10, height: 10)
                    Text(entry.ext.isEmpty ? "no ext" : ".\(entry.ext)")
                        .foregroundStyle(.secondary)
                }
                .help(Format.bytes(entry.size))
            }
        }
    }
}

/// Whole-drive usage bar shown above the folder list: total capacity as the
/// track, used space filled, and (for full-volume scans) the portion the file
/// walk actually accounted for, so any shortfall is visible at a glance.
struct DriveUsageBar: View {
    let usage: DriveUsage
    let scanned: Int64
    let showScanned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(usage.name)
                    .fontWeight(.semibold)
                Spacer()
                Text("\(Int((usage.usedFraction * 100).rounded()))% used")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.callout)

            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Color.secondary.opacity(0.5))
                        .frame(width: max(2, width * usage.usedFraction))
                    if showScanned, usage.total > 0 {
                        let scannedFrac = Double(min(scanned, usage.used)) / Double(usage.total)
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(2, width * scannedFrac))
                    }
                }
            }
            .frame(height: 9)

            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var caption: String {
        let base = "\(Format.bytes(usage.used)) used of \(Format.bytes(usage.total)) · \(Format.bytes(usage.free)) free"
        guard showScanned else { return base }
        let gap = usage.used - scanned
        // Only call out a gap worth explaining (more than ~1 GB).
        guard gap > 1_000_000_000 else { return base }
        return base + "\nScan reached \(Format.bytes(scanned)); \(Format.bytes(gap)) not scanned (protected folders or other volumes)."
    }
}

struct SizeBarView: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.primary.opacity(0.08))
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.7))
                    .frame(width: max(1, geometry.size.width * fraction))
            }
        }
        .frame(width: 64, height: 7)
    }
}
