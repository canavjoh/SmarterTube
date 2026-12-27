#if os(macOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

@Suite("Mac app model")
@MainActor
struct MacAppModelTests {

    private func makeModel() -> MacAppModel {
        MacAppModel(api: InnerTubeAPI(), settings: SettingsStore(), auth: AuthService())
    }

    private func video(_ id: String, isShort: Bool = false, channel: String? = nil) -> Video {
        Video(id: id, title: id, channelTitle: "", channelId: channel, isShort: isShort)
    }

    @Test("Changing the sidebar selection leaves any open page")
    func selectionResetsPath() {
        let model = makeModel()
        model.openChannel(id: "UC1")
        #expect(model.path == [.channel(id: "UC1")])
        model.selection = .queue
        #expect(model.path.isEmpty)
    }

    @Test("Opening the channel already on screen doesn't stack a second copy")
    func sameChannelIsNotStacked() {
        let model = makeModel()
        model.openChannel(id: "UC1")
        model.openChannel(id: "UC1")
        #expect(model.path.count == 1)
    }

    @Test("Nothing is shown and commands are harmless when no video is open")
    func idleState() {
        let model = makeModel()
        model.togglePlayPause()
        model.playNext()
        model.showWatchPage()
        #expect(model.placement == .none)
        #expect(model.path.isEmpty)
        #expect(model.currentVideo == nil)
    }

    @Test("Feed filter applies preferences and removes duplicates")
    func feedFilter() {
        var settings = AppSettings()
        settings.hideShorts = true
        settings.blockedChannels = ["UCblocked": "Blocked"]
        let result = MacAppModel.filter(
            [video("a"), video("a"), video("b", isShort: true), video("c", channel: "UCblocked"), video("d")],
            settings: settings)
        #expect(result.map(\.id) == ["a", "d"])
    }

    @Test(
        "Finds the video in pasted text",
        arguments: [
            "https://www.youtube.com/watch?v=jNQXAC9IVRw&t=5", "youtu.be/jNQXAC9IVRw?si=abc",
            "www.youtube.com/shorts/jNQXAC9IVRw", "https://www.youtube.com/live/jNQXAC9IVRw",
            "Look at this: https://youtu.be/jNQXAC9IVRw.",
        ])
    func pastedLinks(text: String) {
        #expect(MacAppModel.videoID(inPasted: text) == "jNQXAC9IVRw")
    }

    @Test("Ordinary searches aren't mistaken for links", arguments: ["cat videos", "youtube.com", ""])
    func searchesAreNotLinks(text: String) {
        #expect(MacAppModel.videoID(inPasted: text) == nil)
    }

    @Test("Titles become usable file names")
    func fileNames() {
        #expect(MacAppModel.fileName(for: "AC/DC: Live") == "AC-DC- Live")
        #expect(MacAppModel.fileName(for: "...") == "YouTube Video")
    }

    @Test("Live videos can't be downloaded")
    func liveIsNotDownloadable() {
        let model = makeModel()
        var live = video("live-test-video")
        #expect(model.downloads.canDownload(live))
        live.isLive = true
        #expect(!model.downloads.canDownload(live))
    }

    @Test("File sizes are read from YouTube's headers and addresses")
    func streamSizes() throws {
        #expect(StreamRange.total(in: "bytes 0-99/1234") == 1234)
        #expect(StreamRange.total(in: nil) == nil)
        let url = try #require(URL(string: "https://example.com/videoplayback?itag=137&clen=42"))
        #expect(StreamRange.declaredSize(of: url) == 42)
    }

    @Test("Reads whether the account is subscribed from a channel page")
    func subscriptionState() {
        let page: [String: Any] = ["header": ["buttons": [["subscribeButtonRenderer": ["subscribed": true]]]]]
        #expect(InnerTubeAPI.parseIsSubscribed(from: page) == true)
        #expect(InnerTubeAPI.parseIsSubscribed(from: ["header": [:] as [String: Any]]) == nil)
    }

    @Test("Speeds read naturally")
    func speedLabels() {
        #expect(MacAppModel.speedLabel(1) == "Normal")
        #expect(MacAppModel.speedLabel(2) == "2×")
    }
}
#endif
