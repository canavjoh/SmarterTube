import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Download plan")
struct DownloadPlanTests {

    private func format(
        _ mime: String, width: Int = 0, height: Int = 0, bitrate: Int = 1, query: String = "c=VISIONOS"
    ) -> VideoFormat {
        VideoFormat(
            label: "", width: width, height: height, fps: 30, mimeType: mime,
            url: URL(string: "https://example.com/v?\(query)"), bitrate: bitrate)
    }

    private func info(_ formats: [VideoFormat]) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "a", title: "", channelTitle: ""), formats: formats, hlsURL: nil, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
    }

    private let h264 = "video/mp4; codecs=\"avc1.640028\""
    private let aac = "audio/mp4; codecs=\"mp4a.40.2\""

    @Test("Picks the best H.264 picture within the quality limit")
    func respectsLimit() {
        let info = info([
            format(h264, width: 1920, height: 1080), format(h264, width: 1280, height: 720),
            format("video/mp4; codecs=\"av01.0.12M.08\"", width: 3840, height: 2160), format(aac),
        ])
        #expect(info.separateDownloadPlan(maxHeight: nil)?.height == 1080)
        #expect(info.separateDownloadPlan(maxHeight: 720)?.height == 720)
        #expect(info.separateDownloadPlan(maxHeight: 144)?.height == 720)
    }

    @Test("Counts a vertical video by its shorter side")
    func verticalVideo() {
        let info = info([format(h264, width: 1080, height: 1920), format(aac)])
        #expect(info.separateDownloadPlan(maxHeight: 1080)?.height == 1080)
    }

    @Test("Prefers the original sound over a dub with a higher bitrate")
    func originalAudio() {
        let original = format(aac, bitrate: 1, query: "xtags=acont%3Doriginal%3Alang%3Den")
        let dub = format(aac, bitrate: 9, query: "xtags=acont%3Ddubbed-auto%3Alang%3Dde")
        let picture = format(h264, width: 1280, height: 720)
        let plan = info([picture, dub, original]).separateDownloadPlan(maxHeight: nil)
        #expect(plan == .separate(video: picture, audio: original))
    }

    @Test("Ignores streams that can't be fetched as files")
    func skipsTVStreams() {
        let info = info([format(h264, width: 1280, height: 720, query: "c=TVHTML5"), format(aac)])
        #expect(info.separateDownloadPlan(maxHeight: nil) == nil)
        #expect(info.combinedDownloadPlan() == nil)
    }

    @Test("Finds the single file with picture and sound")
    func combined() {
        let both = format("video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"", width: 640, height: 360)
        #expect(info([both]).combinedDownloadPlan() == .combined(both))
        #expect(info([both]).separateDownloadPlan(maxHeight: nil) == nil)
    }
}
