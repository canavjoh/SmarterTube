#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MacDownloadsView

struct MacDownloadsView: View {
    @Environment(MacAppModel.self) private var model
    @State private var selection: String?

    var body: some View {
        let downloads = model.downloads
        let finished = downloads.finished
        Group {
            if finished.isEmpty, downloads.items.isEmpty {
                ContentUnavailableView(
                    "No Downloads", systemImage: "arrow.down.circle",
                    description: Text("Right-click a video and choose Download to watch it offline."))
            } else {
                List(selection: $selection) {
                    if !downloads.items.isEmpty {
                        Section("In Progress") {
                            ForEach(downloads.items) { MacDownloadProgressRow(item: $0) }
                        }
                    }
                    if !finished.isEmpty {
                        Section("Saved on This Mac") {
                            ForEach(finished) { MacDownloadedRow(entry: $0).tag($0.videoId) }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: String.self) { ids in
                    if let video = finished.first(where: { ids.contains($0.videoId) })?.video {
                        Button("Play") { model.play(video) }
                        Button("Play Next") { model.enqueue(video, next: true) }
                        Button("Add to Queue") { model.enqueue(video, next: false) }
                        Divider()
                        MacDownloadMenuItems(video: video)
                        if let id = video.channelId, !id.isEmpty {
                            Button("Go to Channel") { model.openChannel(id: id) }
                        }
                        Button("Copy Link") { model.copyLink(video) }
                    }
                } primaryAction: { ids in
                    if let entry = finished.first(where: { ids.contains($0.videoId) }) { model.play(entry.video) }
                }
            }
        }
        .navigationTitle("Downloads")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.open(downloads.folder) }
                    .disabled(finished.isEmpty)
                    .help("Show downloads in Finder")
            }
        }
    }
}

private struct MacDownloadedRow: View {
    let entry: DownloadedVideo

    var body: some View {
        HStack(spacing: 12) {
            MacVideoRow(video: entry.video)
            Text(details).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Menu("Download Options", systemImage: "ellipsis.circle") { MacDownloadMenuItems(video: entry.video) }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .padding(.vertical, 4)
    }

    /// "1080p · 143 MB"
    private var details: String {
        let bytes = (try? entry.fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return [
            entry.height.map { "\($0)p" },
            bytes.map { Int64($0).formatted(.byteCount(style: .file)) },
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}

private struct MacDownloadProgressRow: View {
    let item: MacDownloads.Item
    @Environment(MacAppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            MacThumbnail(video: item.video, cornerRadius: 6).frame(width: 96, height: 54)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.video.title.isEmpty ? "YouTube Video" : model.displayTitle(for: item.video))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if case .downloading(let fraction) = item.phase {
                    ProgressView(value: fraction).frame(maxWidth: 360)
                }
                Text(item.phase.label)
                    .font(.caption)
                    .foregroundStyle(item.phase.isFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            if item.phase.isFailed {
                Button("Try Again") { model.download(item.video) }
            }
            Button(item.phase.isFailed ? "Remove" : "Cancel", systemImage: "xmark.circle.fill") {
                model.downloads.cancel(item.id)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(item.phase.isFailed ? "Remove from list" : "Cancel download")
        }
        .padding(.vertical, 4)
    }
}

extension MacDownloads.Phase {
    var label: String {
        switch self {
        case .waiting: return "Waiting"
        case .preparing: return "Getting ready…"
        case .downloading(let fraction): return "Downloading, \(Int(fraction * 100))%"
        case .finishing: return "Finishing…"
        case .failed(let reason): return reason
        }
    }
}

// MARK: - Menu items and button

/// Download, cancel, or manage the saved copy, depending on where the video is at.
struct MacDownloadMenuItems: View {
    let video: Video
    @Environment(MacAppModel.self) private var model

    var body: some View {
        if let entry = model.downloads.entry(for: video.id) {
            Button("Save a Copy…") { model.saveCopy(of: entry) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.fileURL]) }
            Button("Delete Download", role: .destructive) { model.deleteDownload(entry) }
            Divider()
        } else if model.downloads.canDownload(video) {
            Button("Download") { model.download(video) }
            Divider()
        } else if model.downloads.phase(for: video.id) != nil {
            Button("Cancel Download") { model.downloads.cancel(video.id) }
            Divider()
        }
    }
}

/// The watch page's download control.
struct MacDownloadButton: View {
    let video: Video
    @Environment(MacAppModel.self) private var model

    var body: some View {
        let downloads = model.downloads
        if downloads.entry(for: video.id) != nil {
            Menu("Downloaded", systemImage: "arrow.down.circle.fill") { MacDownloadMenuItems(video: video) }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Downloaded")
        } else if downloads.canDownload(video) {
            Button("Download", systemImage: "arrow.down.circle") { model.download(video) }
                .help("Download to watch offline")
        } else if let phase = downloads.phase(for: video.id) {
            Button {
                model.show(.downloads)
            } label: {
                if case .downloading(let fraction) = phase {
                    Text("\(Int(fraction * 100))%").monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .help("\(phase.label). Click to see downloads.")
            .accessibilityLabel(phase.label)
        }
    }
}

// MARK: - Actions

extension MacAppModel {
    func download(_ video: Video) {
        guard downloads.canDownload(video) else { return }
        downloads.add(video)
        toast = "Added to Downloads"
    }

    func deleteDownload(_ entry: DownloadedVideo) {
        downloads.delete(entry.videoId)
        toast = "Download deleted"
    }

    func saveCopy(of entry: DownloadedVideo) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = Self.fileName(for: entry.title)
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let source = entry.fileURL
        Task {
            do {
                try await Task.detached {
                    // The save panel has already asked about replacing an existing file.
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.copyItem(at: source, to: destination)
                }.value
                toast = "Saved \(destination.lastPathComponent)"
            } catch {
                toast = error.localizedDescription
            }
        }
    }

    /// A title made safe to use as a file name.
    nonisolated static func fileName(for title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? "YouTube Video" : String(cleaned.prefix(120))
    }
}
#endif
