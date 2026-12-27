#if os(macOS)
import AVFoundation
import AppKit
import Observation
import SmartTubeIOSCore
import os

private let downloadLog = Logger(subsystem: appSubsystem, category: "MacDownloads")

// MARK: - MacDownloads
//
// Saves videos for offline viewing. Downloads run one at a time in the order they were added;
// finished ones are recorded in `DownloadStore`. The iOS `VideoDownloadService` saves through the
// Photos library, so the Mac doesn't use it.

@MainActor
@Observable
final class MacDownloads {

    enum Phase: Equatable {
        case waiting
        case preparing
        case downloading(Double)
        case finishing
        case failed(String)
    }

    struct Item: Identifiable {
        var video: Video
        var phase: Phase
        var id: String { video.id }
    }

    private(set) var items: [Item] = []

    @ObservationIgnored private let api: InnerTubeAPI
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let store = DownloadStore.shared
    @ObservationIgnored private var current: (id: String, task: Task<Void, Never>)?

    init(api: InnerTubeAPI, settings: SettingsStore) {
        self.api = api
        self.settings = settings
    }

    // MARK: State

    /// Newest first.
    var finished: [DownloadedVideo] { store.entries.sorted { $0.downloadedAt > $1.downloadedAt } }
    var folder: URL { store.downloadsDirectory }
    var activeCount: Int { items.filter { !$0.phase.isFailed }.count }

    func entry(for videoID: String) -> DownloadedVideo? { store.entry(for: videoID) }
    func phase(for videoID: String) -> Phase? { items.first { $0.id == videoID }?.phase }

    func canDownload(_ video: Video) -> Bool {
        guard !video.isLive, !video.isUpcoming, entry(for: video.id) == nil else { return false }
        return phase(for: video.id)?.isFailed ?? true
    }

    // MARK: Actions

    func add(_ video: Video) {
        guard canDownload(video) else { return }
        items.removeAll { $0.id == video.id }
        items.append(Item(video: video, phase: .waiting))
        startNext()
    }

    /// Stops a download, or clears a failed one from the list.
    func cancel(_ videoID: String) {
        items.removeAll { $0.id == videoID }
        if current?.id == videoID { current?.task.cancel() }
    }

    func delete(_ videoID: String) { store.remove(videoId: videoID) }

    // MARK: Work

    private func startNext() {
        guard current == nil, let next = items.first(where: { $0.phase == .waiting }) else { return }
        setPhase(.preparing, for: next.id)
        let task = Task {
            // Keeps the Mac awake and the app at full speed until the download ends.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Downloading a video")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let entry = try await save(next.video)
                store.add(entry)
                items.removeAll { $0.id == next.id }
            } catch {
                // A cancelled download has already left the list, unless it was added again since.
                if !Task.isCancelled {
                    downloadLog.error("Download failed for \(next.id, privacy: .public): \(error, privacy: .public)")
                    setPhase(.failed(error.localizedDescription), for: next.id)
                }
            }
            current = nil
            startNext()
        }
        current = (next.id, task)
    }

    private func setPhase(_ phase: Phase, for videoID: String) {
        guard let index = items.firstIndex(where: { $0.id == videoID }) else { return }
        items[index].phase = phase
    }

    private struct Source {
        let name: String
        let userAgent: String
        let info: @MainActor () async throws -> PlayerInfo
    }

    /// The players whose stream addresses can be fetched without a browser session, best first.
    private func sources(for id: String) -> [Source] {
        [
            Source(name: "VisionOS", userAgent: InnerTubeClients.VisionOS.userAgent) { [api] in
                try await api.fetchPlayerInfoVisionOS(videoId: id)
            },
            Source(name: "AndroidVR", userAgent: InnerTubeClients.AndroidVR.userAgent) { [api] in
                try await api.fetchPlayerInfoAndroidVR(videoId: id)
            },
            Source(name: "Android", userAgent: InnerTubeClients.Android.userAgent) { [api] in
                try await api.fetchPlayerInfoAndroid(videoId: id)
            },
        ]
    }

    private func save(_ video: Video) async throws -> DownloadedVideo {
        let workFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("download-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workFolder) }

        var lastError: Error = MacDownloadError.noStreams
        var lowQuality: [(source: Source, info: PlayerInfo, plan: DownloadPlan)] = []
        for source in sources(for: video.id) {
            do {
                let info = try await source.info()
                if let plan = info.combinedDownloadPlan() { lowQuality.append((source, info, plan)) }
                guard let plan = info.separateDownloadPlan(maxHeight: settings.settings.preferredQuality.maxHeight)
                else {
                    downloadLog.notice("\(source.name, privacy: .public): no HD files, \(info.formats.count) formats")
                    continue
                }
                return try await save(video, info: info, plan: plan, source: source, in: workFolder)
            } catch {
                try Task.checkCancellation()
                downloadLog.notice("\(source.name, privacy: .public) failed: \(error, privacy: .public)")
                lastError = error
            }
        }
        for option in lowQuality {
            do {
                return try await save(video, info: option.info, plan: option.plan, source: option.source, in: workFolder)
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        throw lastError
    }

    private func save(
        _ video: Video, info: PlayerInfo, plan: DownloadPlan, source: Source, in workFolder: URL
    ) async throws -> DownloadedVideo {
        let id = video.id
        downloadLog.notice(
            "Downloading \(id, privacy: .public) at \(plan.height)p using \(source.name, privacy: .public)")
        let fetcher = StreamFetcher(userAgent: source.userAgent) { [weak self] fraction in
            // Cancelled and then added again: the new entry isn't this download's to update.
            guard !Task.isCancelled else { return }
            await self?.setPhase(.downloading(fraction), for: id)
        }
        let picture = workFolder.appendingPathComponent("video.mp4")
        let sound = workFolder.appendingPathComponent("audio.m4a")
        var finished = picture
        switch plan {
        case .combined(let format):
            guard let url = format.url else { throw MacDownloadError.noStreams }
            try await fetcher.fetch([(url, picture)])
        case .separate(let videoFormat, let audioFormat):
            guard let videoURL = videoFormat.url, let audioURL = audioFormat.url else {
                throw MacDownloadError.noStreams
            }
            try await fetcher.fetch([(videoURL, picture), (audioURL, sound)])
            setPhase(.finishing, for: id)
            finished = workFolder.appendingPathComponent("finished.mp4")
            try await MacVideoJoiner.join(video: picture, audio: sound, into: finished)
        }
        try Task.checkCancellation()

        let thumbnail = await saveThumbnail(for: video)
        try Task.checkCancellation()
        let destination = store.destinationURL(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: finished, to: destination)
        // Videos opened from a link start with no title.
        return DownloadedVideo(
            videoId: id, title: video.title.isEmpty ? info.video.title : video.title,
            channelTitle: video.channelTitle.isEmpty ? info.video.channelTitle : video.channelTitle,
            thumbnailURL: thumbnail ?? video.thumbnailURL, duration: info.video.duration ?? video.duration ?? 0,
            fileURL: destination, downloadedAt: Date(), channelId: video.channelId ?? info.video.channelId,
            height: plan.height > 0 ? plan.height : nil)
    }

    private func saveThumbnail(for video: Video) async -> URL? {
        let file = store.thumbnailURL(for: video.id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in ([video.maxResThumbnailURL] + video.highResThumbnailFallbackURLs).compactMap({ $0 }) {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                (response as? HTTPURLResponse)?.statusCode == 200, (try? data.write(to: file, options: .atomic)) != nil
            else { continue }
            return file
        }
        return nil
    }
}

extension MacDownloads.Phase {
    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

enum MacDownloadError: LocalizedError {
    case noStreams
    case refused(Int)
    case incomplete
    case couldNotJoin

    var errorDescription: String? {
        switch self {
        case .noStreams: return "YouTube didn't offer a file for this video."
        case .refused(let status): return "YouTube refused the download (error \(status))."
        case .incomplete: return "The download stopped before it finished."
        case .couldNotJoin: return "The picture and sound couldn't be combined."
        }
    }
}

// MARK: - StreamFetcher

/// Downloads files in pieces. YouTube slows a single long request down to playback speed.
private actor StreamFetcher {
    private static let pieceSize: Int64 = 8 * 1024 * 1024
    private static let attempts = 4

    private let session = URLSession(configuration: .ephemeral)
    private let userAgent: String
    private let onProgress: @Sendable (Double) async -> Void

    init(userAgent: String, onProgress: @escaping @Sendable (Double) async -> Void) {
        self.userAgent = userAgent
        self.onProgress = onProgress
    }

    func fetch(_ files: [(source: URL, destination: URL)]) async throws {
        defer { session.finishTasksAndInvalidate() }
        var sizes = files.map { StreamRange.declaredSize(of: $0.source) ?? 0 }
        var received: Int64 = 0
        await onProgress(0)
        for (index, file) in files.enumerated() {
            FileManager.default.createFile(atPath: file.destination.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file.destination)
            defer { try? handle.close() }
            var offset: Int64 = 0
            var size = Int64.max
            while offset < size {
                let (data, total) = try await piece(of: file.source, from: offset)
                guard !data.isEmpty else { throw MacDownloadError.incomplete }
                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                received += Int64(data.count)
                size = total
                sizes[index] = size
                await onProgress(min(Double(received) / Double(max(sizes.reduce(0, +), 1)), 1))
            }
        }
    }

    private func piece(of url: URL, from offset: Int64) async throws -> (data: Data, total: Int64) {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=\(offset)-\(offset + Self.pieceSize - 1)", forHTTPHeaderField: "Range")
        var attempt = 1
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw MacDownloadError.incomplete }
                if http.statusCode == 206,
                    let total = StreamRange.total(in: http.value(forHTTPHeaderField: "Content-Range"))
                {
                    return (data, total)
                }
                // The server ignored the range and sent the whole file.
                if http.statusCode == 200, offset == 0 { return (data, Int64(data.count)) }
                throw MacDownloadError.refused(http.statusCode)
            } catch {
                try Task.checkCancellation()
                if case MacDownloadError.refused(let status) = error, status < 500 { throw error }
                guard attempt < Self.attempts else { throw error }
                try await Task.sleep(for: .seconds(attempt * 2))
                attempt += 1
            }
        }
    }
}

enum StreamRange {
    /// Total size from a header such as "bytes 0-99/1234".
    static func total(in contentRange: String?) -> Int64? {
        contentRange?.split(separator: "/").last.flatMap { Int64($0) }
    }

    /// The file size YouTube puts in its stream addresses.
    static func declaredSize(of url: URL) -> Int64? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "clen" }?.value.flatMap { Int64($0) }
    }
}

// MARK: - MacVideoJoiner

private enum MacVideoJoiner {
    /// Combines a silent video and its sound without re-encoding either.
    static func join(video: URL, audio: URL, into output: URL) async throws {
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        let composition = AVMutableComposition()
        guard let videoSource = try await videoAsset.loadTracks(withMediaType: .video).first,
            let audioSource = try await audioAsset.loadTracks(withMediaType: .audio).first,
            let videoTrack = composition.addMutableTrack(
                withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let audioTrack = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MacDownloadError.couldNotJoin }
        let videoRange = try await videoSource.load(.timeRange)
        let audioRange = try await audioSource.load(.timeRange)
        try videoTrack.insertTimeRange(videoRange, of: videoSource, at: .zero)
        try audioTrack.insertTimeRange(audioRange, of: audioSource, at: .zero)
        videoTrack.preferredTransform = try await videoSource.load(.preferredTransform)

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw MacDownloadError.couldNotJoin
        }
        export.shouldOptimizeForNetworkUse = true
        if #available(macOS 15, *) {
            try await export.export(to: output, as: .mp4)
        } else {
            export.outputURL = output
            export.outputFileType = .mp4
            await export.export()
            guard export.status == .completed else { throw export.error ?? MacDownloadError.couldNotJoin }
        }
    }
}
#endif
