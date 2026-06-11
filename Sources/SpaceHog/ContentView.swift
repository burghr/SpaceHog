import AppKit
import SwiftUI

struct ContentView: View {
    @StateObject private var model = ScanModel()
    @State private var volumes: [VolumeInfo] = []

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
            VStack(spacing: 8) {
                ForEach(volumes) { volume in
                    volumeButton(volume)
                }
                Button("Choose Folder…") { model.chooseFolder() }
                    .controlSize(.large)
                    .padding(.top, 4)
            }
            .padding(.top, 8)
            Text("Tip: scanning a whole disk or your home folder may trigger macOS privacy prompts.\nGrant access (or Full Disk Access) for complete results.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .onAppear { volumes = VolumeInfo.mounted() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            volumes = VolumeInfo.mounted()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            volumes = VolumeInfo.mounted()
        }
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
        List(selection: $model.selection) {
            OutlineGroup(root.children, children: \.outlineChildren) { node in
                row(node)
            }
        }
        .listStyle(.inset)
        // FileNode is a plain class; re-id the list after mutations so rows refresh.
        .id(model.refreshTick)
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
