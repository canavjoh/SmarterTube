#if os(macOS)
import AVKit
import SmartTubeIOSCore
import SwiftUI
import WebKit

// MARK: - MacPlayerSurface
//
// Draws the running player, but only in the place that currently owns it. A web view can have
// one superview, so rendering it in two places at once would make them steal it from each other.

struct MacPlayerSurface: View {
    let placement: MacAppModel.Placement
    @Environment(MacAppModel.self) private var model
    @Environment(SettingsStore.self) private var store

    var body: some View {
        ZStack {
            Color.black
            if model.placement == placement {
                switch model.engine {
                case .embed(let vm):
                    MacEmbedHost(vm: vm)
                case .direct(let vm):
                    MacDirectHost(
                        player: vm.player, gravity: store.settings.videoGravityMode.avGravity,
                        showsControls: placement != .mini)
                    if placement != .mini { MacDirectOverlay(vm: vm) }
                case nil:
                    EmptyView()
                }
                if placement != .mini {
                    MacSponsorPrompt()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 20)
                        .padding(.bottom, 72)
                }
            }
        }
    }
}

// MARK: - Embedded player host

/// Moves the video's web view into this container. The view model owns the web view, so audio
/// continues while it moves between the watch page, mini player and full screen.
private struct MacEmbedHost: NSViewRepresentable {
    let vm: TOSPlayerViewModel

    func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView()
        view.vm = vm
        return view
    }

    func updateNSView(_ view: ContainerView, context: Context) {
        view.vm = vm
    }

    final class ContainerView: NSView {
        var vm: TOSPlayerViewModel? {
            didSet {
                if vm !== oldValue { oldValue?.webView.removeFromSuperview() }
                attach()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        private func attach() {
            guard let vm, window != nil else { return }
            if vm.webView.superview !== self {
                vm.webView.frame = bounds
                vm.webView.autoresizingMask = [.width, .height]
                addSubview(vm.webView)
            }
            vm.startIfNeededWhenWindowReady()
        }
    }
}

// MARK: - Direct player host

/// AVKit's own player view: native transport controls, Picture in Picture and AirPlay.
private struct MacDirectHost: NSViewRepresentable {
    let player: AVPlayer
    let gravity: AVLayerVideoGravity
    let showsControls: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.allowsPictureInPicturePlayback = true
        // MacNowPlaying publishes the title and artwork, which AVKit doesn't know.
        view.updatesNowPlayingInfoCenter = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        view.videoGravity = gravity
        view.controlsStyle = showsControls ? .floating : .none
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

private struct MacDirectOverlay: View {
    let vm: PlaybackViewModel
    @Environment(MacAppModel.self) private var model

    var body: some View {
        if let error = vm.error, !vm.isLoading {
            ContentUnavailableView {
                Label("Can't Play This Video", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button("Try Again") { vm.retryLoad() }
                Button("Use YouTube Player") { model.switchPlayer() }
                    .help("YouTube may show ads in its own player")
            }
            .background(.black)
            .environment(\.colorScheme, .dark)
        } else if vm.isLoading {
            ProgressView().controlSize(.large).environment(\.colorScheme, .dark).allowsHitTesting(false)
        } else if let cue = vm.currentCaptionCue {
            CaptionCueView(text: cue.text)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 28)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - SponsorBlock prompt

private struct MacSponsorPrompt: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        Group {
            switch model.sponsorPrompt {
            case .offerSkip(let segment):
                button("Skip \(segment.category.displayName)", "forward.fill")
            case .skipped(let segment):
                button("Skipped \(segment.category.displayName). Undo", "arrow.uturn.backward")
            case nil:
                EmptyView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.sponsorPrompt == nil)
    }

    private func button(_ title: String, _ symbol: String) -> some View {
        Button {
            model.acceptSponsorPrompt()
        } label: {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .transition(.opacity)
    }
}
#endif
