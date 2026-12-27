import Foundation

// MARK: - DownloadPlan

/// The streams to fetch to save a video as an MP4 that Apple's players open.
public enum DownloadPlan: Equatable, Sendable {
    /// Picture and sound as two files, joined after downloading. YouTube offers HD only this way.
    case separate(video: VideoFormat, audio: VideoFormat)
    /// One file with both, usually 360p.
    case combined(VideoFormat)

    public var height: Int {
        switch self {
        case .separate(let video, _): return video.pictureHeight
        case .combined(let format): return format.pictureHeight
        }
    }
}

extension VideoFormat {
    /// The "p" number: the shorter side, so a vertical 1080×1920 video counts as 1080.
    var pictureHeight: Int { width > 0 ? min(width, height) : height }

    fileprivate var isDownloadable: Bool {
        guard let text = url?.absoluteString else { return false }
        // TV streams use YouTube's own streaming protocol and can't be fetched as files.
        return !text.contains("c=TVHTML5")
    }

    /// Original sound, rather than a dubbed, described or volume-levelled version.
    fileprivate var isOriginalAudio: Bool {
        let text = url?.absoluteString.removingPercentEncoding ?? ""
        return !text.contains("acont=dubbed") && !text.contains("acont=descriptive") && !text.contains("drc=1")
    }
}

extension PlayerInfo {
    /// Best H.264 picture with the original AAC sound, no taller than `maxHeight`. If everything is
    /// taller than that, the smallest one.
    public func separateDownloadPlan(maxHeight: Int?) -> DownloadPlan? {
        let videos = formats.filter {
            $0.isDownloadable && $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains("avc1")
                && !$0.mimeType.contains("mp4a") && $0.pictureHeight > 0
        }
        let sounds = formats.filter {
            $0.isDownloadable && $0.mimeType.hasPrefix("audio/mp4") && $0.mimeType.contains("mp4a")
        }
        let limit = maxHeight ?? .max
        let best = videos.filter { $0.pictureHeight <= limit }.max { Self.quality($0) < Self.quality($1) }
        let originals = sounds.filter(\.isOriginalAudio)
        guard let video = best ?? videos.min(by: { Self.quality($0) < Self.quality($1) }),
            let audio = (originals.isEmpty ? sounds : originals).max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) })
        else { return nil }
        return .separate(video: video, audio: audio)
    }

    public func combinedDownloadPlan() -> DownloadPlan? {
        formats.filter {
            $0.isDownloadable && $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains("avc1")
                && $0.mimeType.contains("mp4a")
        }
        .max { Self.quality($0) < Self.quality($1) }
        .map(DownloadPlan.combined)
    }

    private static func quality(_ format: VideoFormat) -> (Int, Int, Int) {
        (format.pictureHeight, format.fps, format.bitrate ?? 0)
    }
}
