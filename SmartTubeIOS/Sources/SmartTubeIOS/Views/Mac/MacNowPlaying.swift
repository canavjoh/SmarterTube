#if os(macOS)
import AppKit
import MediaPlayer
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacNowPlaying
//
// Control Center, media keys and AirPods for the direct player. The embedded player needs
// nothing here: WebKit publishes its own Now Playing session.

struct MacNowPlaying: ViewModifier {
    @Environment(MacAppModel.self) private var model
    @State private var center = MacNowPlayingCenter()

    func body(content: Content) -> some View {
        content
            .onChange(of: signature, initial: true) { _, _ in center.update(from: model) }
    }

    /// Changes when Now Playing needs a refresh. The elapsed time is not included: the system
    /// extrapolates it from the playback rate.
    private var signature: [String] {
        guard !model.usesEmbed, let video = model.currentVideo else { return [] }
        return [video.id, model.currentTitle, "\(model.isPlaying)", "\(Int(model.duration))"]
    }
}

@MainActor
private final class MacNowPlayingCenter {
    private var isRegistered = false
    private var artworkVideoID: String?
    private var artwork: MPMediaItemArtwork?

    func update(from model: MacAppModel) {
        guard !model.usesEmbed, let video = model.currentVideo else {
            unregister()
            return
        }
        register(model)
        publish(model, video)
        guard artworkVideoID != video.id else { return }
        artworkVideoID = video.id
        artwork = nil
        guard let url = video.highQualityThumbnailURL else { return }
        Task { [weak self, weak model] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), let self, let model,
                self.artworkVideoID == video.id
            else { return }
            self.artwork = Self.makeArtwork(from: data)
            self.publish(model, video)
        }
    }

    private func publish(_ model: MacAppModel, _ video: Video) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: model.currentTitle,
            MPMediaItemPropertyArtist: video.channelTitle,
            MPMediaItemPropertyPlaybackDuration: model.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: model.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: model.isPlaying ? model.settings.settings.playbackSpeed : 0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = model.isPlaying ? .playing : .paused
    }

    /// MediaPlayer calls the provider on its own queue, so the closure must not be main-actor
    /// isolated. It captures the image data rather than an NSImage, which isn't Sendable.
    private nonisolated static func makeArtwork(from data: Data) -> MPMediaItemArtwork? {
        guard let size = NSImage(data: data)?.size else { return nil }
        return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(data: data) ?? NSImage() }
    }

    private func register(_ model: MacAppModel) {
        guard !isRegistered else { return }
        isRegistered = true
        let commands = MPRemoteCommandCenter.shared()
        let handle: (MPRemoteCommand, @escaping @MainActor (MacAppModel) -> Void) -> Void = { [weak model] command, action in
            command.addTarget { [weak model] _ in
                Task { @MainActor in
                    if let model { action(model) }
                }
                return .success
            }
        }
        handle(commands.playCommand) { if !$0.isPlaying { $0.togglePlayPause() } }
        handle(commands.pauseCommand) { if $0.isPlaying { $0.togglePlayPause() } }
        handle(commands.togglePlayPauseCommand) { $0.togglePlayPause() }
        handle(commands.nextTrackCommand) { $0.playNext() }
        handle(commands.previousTrackCommand) { $0.playPrevious() }
        commands.changePlaybackPositionCommand.addTarget { [weak model] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in model?.seek(to: position) }
            return .success
        }
    }

    private func unregister() {
        guard isRegistered else { return }
        isRegistered = false
        artworkVideoID = nil
        artwork = nil
        let commands = MPRemoteCommandCenter.shared()
        for command in [
            commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.nextTrackCommand,
            commands.previousTrackCommand, commands.changePlaybackPositionCommand,
        ] {
            command.removeTarget(nil)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }
}
#endif
