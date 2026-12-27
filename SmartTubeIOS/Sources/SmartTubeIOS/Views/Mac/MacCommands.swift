#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - Menu bar
//
// Every action in the interface has a menu item. Single-key shortcuts are handled by
// MacAppModel.installKeyMonitor and listed in Help > Keyboard Shortcuts.

public struct MacCommands: Commands {
    let model: MacAppModel

    public init(model: MacAppModel) {
        self.model = model
    }

    public var body: some Commands {
        SidebarCommands()
        CommandGroup(replacing: .newItem) {
            Button("Open Link from Clipboard") { model.openLinkFromClipboard() }
                .keyboardShortcut("o")
        }
        CommandGroup(after: .textEditing) {
            Button("Search YouTube") { model.isSearchPresented = true }
                .keyboardShortcut("f")
        }
        CommandGroup(before: .sidebar) {
            MacZoomCommands()
            Divider()
        }
        CommandMenu("Go") { MacGoCommands(model: model) }
        CommandMenu("Playback") { MacPlaybackCommands(model: model) }
        CommandGroup(replacing: .help) { MacHelpCommands() }
    }
}

private struct MacZoomCommands: View {
    @AppStorage(MacGridMetrics.key) private var width = MacGridMetrics.defaultWidth

    var body: some View {
        Button("Larger Thumbnails") { width = min(width + MacGridMetrics.step, MacGridMetrics.range.upperBound) }
            .keyboardShortcut("+")
            .disabled(width >= MacGridMetrics.range.upperBound)
        Button("Smaller Thumbnails") { width = max(width - MacGridMetrics.step, MacGridMetrics.range.lowerBound) }
            .keyboardShortcut("-")
            .disabled(width <= MacGridMetrics.range.lowerBound)
        Button("Default Thumbnail Size") { width = MacGridMetrics.defaultWidth }
            .keyboardShortcut("0")
    }
}

private struct MacGoCommands: View {
    let model: MacAppModel

    var body: some View {
        Button("Back") { model.path.removeLast() }
            .keyboardShortcut("[")
            .disabled(model.path.isEmpty)
        Divider()
        Button("Home") { model.show(.section(.home)) }.keyboardShortcut("1")
        Button("Subscriptions") { model.show(.section(.subscriptions)) }.keyboardShortcut("2")
        Button("History") { model.show(.section(.history)) }.keyboardShortcut("3")
        Button("Watch Later") { model.show(.section(.watchLater)) }.keyboardShortcut("4")
        Button("Queue") { model.show(.queue) }.keyboardShortcut("5")
        Button("Downloads") { model.show(.downloads) }.keyboardShortcut("6")
        Divider()
        Button("Now Playing") { model.showWatchPage() }
            .keyboardShortcut("l")
            .disabled(model.engine == nil)
    }
}

private struct MacPlaybackCommands: View {
    let model: MacAppModel

    var body: some View {
        let isIdle = model.engine == nil
        Group {
            Button(model.isPlaying ? "Pause" : "Play") { model.togglePlayPause() }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Next Video") { model.playNext() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!model.hasNext)
            Button("Previous Video") { model.playPrevious() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!model.hasPrevious)
            Divider()
            Button("Skip Back") { model.seekBackward() }
            Button("Skip Forward") { model.seekForward() }
            Button("Mute or Unmute") { model.toggleMute() }
            Menu("Speed") {
                ForEach(AppSettings.availableSpeeds, id: \.self) { speed in
                    Toggle(
                        MacAppModel.speedLabel(speed),
                        isOn: Binding(
                            get: { abs(model.settings.settings.playbackSpeed - speed) < 0.01 },
                            set: { _ in model.setSpeed(speed) }))
                }
            }
            Divider()
            Button(model.isVideoFullScreen ? "Exit Full-Screen Video" : "Full-Screen Video") {
                model.toggleVideoFullScreen()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            Button(model.usesEmbed ? "Switch to Direct Player" : "Switch to YouTube Player") { model.switchPlayer() }
            if let video = model.currentVideo {
                Button("Download") { model.download(video) }
                    .keyboardShortcut("s")
                    .disabled(!model.downloads.canDownload(video))
                Button("Copy Link") { model.copyLink(video) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            Divider()
            Button("Stop") { model.closePlayer() }
                .keyboardShortcut(".")
        }
        .disabled(isIdle)
    }
}

private struct MacHelpCommands: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Keyboard Shortcuts") { openWindow(id: MacShortcutsView.windowID) }
            .keyboardShortcut("/")
        Link("SmartTube on GitHub", destination: URL(string: "https://github.com/milika/SmartTubeIOS")!)
    }
}

// MARK: - Shortcuts window

public struct MacShortcutsView: View {
    public static let windowID = "shortcuts"

    public init() {}

    private let shortcuts: [(String, String)] = [
        ("⌘V or ⌘O", "Play a copied YouTube link"),
        ("Space or K", "Play or pause"),
        ("← and →", "Skip back or forward"),
        ("J and L", "Back or forward 10 seconds"),
        ("0 to 9", "Jump to 0% to 90%"),
        ("< and >", "Slower or faster"),
        ("F", "Full-screen video"),
        ("T", "Hide or show the sidebar"),
        ("M", "Mute"),
        ("⌘S", "Download the video"),
        ("⇧N and ⇧P", "Next or previous video"),
        ("Esc", "Leave full-screen video"),
    ]

    public var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
            ForEach(shortcuts, id: \.0) { keys, action in
                GridRow {
                    Text(keys).fontWeight(.semibold).gridColumnAlignment(.trailing)
                    Text(action)
                }
            }
        }
        .padding(28)
        .fixedSize()
    }
}
#endif
