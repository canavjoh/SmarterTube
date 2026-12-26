#if os(macOS)
import Foundation
import SmartTubeIOSCore
import Testing

@testable import SmartTubeIOS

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

    @Test("Speeds read naturally")
    func speedLabels() {
        #expect(MacAppModel.speedLabel(1) == "Normal")
        #expect(MacAppModel.speedLabel(2) == "2×")
    }
}
#endif
