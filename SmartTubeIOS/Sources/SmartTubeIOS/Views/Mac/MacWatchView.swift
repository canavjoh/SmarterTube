#if os(macOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacWatchView
//
// The video stays put at the top while details scroll below it. Up Next, comments, chapters and
// the queue share a side panel, which moves under the video in narrow windows.

struct MacWatchView: View {
    @Environment(MacAppModel.self) private var model
    @AppStorage("mac.watch.panel") private var showPanel = true

    private static let panelWidth: CGFloat = 340
    private static let wideLayout: CGFloat = 860

    var body: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= Self.wideLayout
            let hasSidePanel = isWide && showPanel
            let videoWidth = geometry.size.width - (hasSidePanel ? Self.panelWidth + 1 : 0)
            let videoHeight = min(videoWidth * 9 / 16, geometry.size.height * (isWide ? 0.78 : 0.55))
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    MacPlayerSurface(placement: .watch)
                        .frame(height: max(videoHeight, 200))
                    if isWide {
                        ScrollView { MacVideoDetails().padding(20) }
                    } else {
                        MacWatchPanel(showsAbout: true)
                    }
                }
                if hasSidePanel {
                    Divider()
                    MacWatchPanel(showsAbout: false).frame(width: Self.panelWidth)
                }
            }
        }
        .navigationTitle(model.currentTitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Previous", systemImage: "backward.end") { model.playPrevious() }
                    .disabled(!model.hasPrevious)
                    .help("Previous video (⇧P)")
                Button("Next", systemImage: "forward.end") { model.playNext() }
                    .disabled(!model.hasNext)
                    .help("Next video (⇧N)")
                Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                    model.toggleVideoFullScreen()
                }
                .help("Full-screen video (F)")
                Button("Side Panel", systemImage: "sidebar.right") { showPanel.toggle() }
                    .help("Show or hide Up Next")
            }
        }
    }
}

// MARK: - Details

private struct MacVideoDetails: View {
    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth
    @State private var avatarURL: URL?
    @State private var pickingPlaylist = false

    var body: some View {
        if let video = model.currentVideo {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.currentTitle)
                    .font(.title2.bold())
                    .textSelection(.enabled)
                HStack(spacing: 12) {
                    MacAvatar(url: avatarURL, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        MacChannelLink(video: video)
                        if let details = video.macDetails {
                            Text(details).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 12)
                    actions(video)
                }
                if let text = model.currentDescription, !text.isEmpty {
                    Divider()
                    Text(Self.linked(text))
                        .textSelection(.enabled)
                        .frame(maxWidth: 720, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: video.channelId) {
                avatarURL = nil
                guard let id = video.channelId, !id.isEmpty else { return }
                avatarURL = try? await model.api.fetchChannelThumbnailURL(channelId: id)
            }
            .sheet(isPresented: $pickingPlaylist) {
                PlaylistPickerSheet(mode: .copy, video: video, sourcePlaylistId: nil, api: model.api) { result in
                    switch result {
                    case .success(let playlist): model.toast = "Added to \(playlist.title)"
                    case .failure(let error): model.toast = error.localizedDescription
                    }
                }
                .frame(width: 380, height: 460)
            }
        }
    }

    @ViewBuilder private func actions(_ video: Video) -> some View {
        HStack(spacing: 8) {
            if auth.isSignedIn {
                ControlGroup {
                    Button("Like", systemImage: model.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup") {
                        model.like()
                    }
                    .help("Like")
                    Button(
                        "Dislike",
                        systemImage: model.likeStatus == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                    ) {
                        model.dislike()
                    }
                    .help("Dislike")
                }
                .fixedSize()
                Menu("Save", systemImage: "bookmark") {
                    Button("Save to Watch Later") { model.saveToWatchLater(video) }
                    Button("Add to Playlist…") { pickingPlaylist = true }
                }
                .fixedSize()
            }
            MacDownloadButton(video: video)
            if let url = video.shareURL {
                ShareLink(item: url).labelStyle(.iconOnly).help("Share")
            }
            MacPlaybackMenu()
        }
        .labelStyle(.iconOnly)
    }

    private static func linked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return result
        }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, let range = Range(match.range, in: text),
                let target = Range(range, in: result)
            else { continue }
            result[target].link = url
        }
        return result
    }
}

/// Speed, sleep timer, captions, audio, quality and player choice.
struct MacPlaybackMenu: View {
    @Environment(MacAppModel.self) private var model
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Menu("Playback Options", systemImage: "ellipsis.circle") {
            Picker("Speed", selection: Binding(get: { store.settings.playbackSpeed }, set: model.setSpeed)) {
                ForEach(AppSettings.availableSpeeds, id: \.self) { Text(MacAppModel.speedLabel($0)).tag($0) }
            }
            .pickerStyle(.menu)
            if case .direct(let vm) = model.engine { directOptions(vm) }
            Picker(
                "Sleep Timer", selection: Binding(get: { model.sleepTimerMinutes }, set: model.setSleepTimer)
            ) {
                Text("Off").tag(nil as Int?)
                ForEach(PlaybackViewModel.sleepTimerOptions, id: \.self) { Text("\($0) Minutes").tag($0 as Int?) }
            }
            .pickerStyle(.menu)
            Toggle("Loop", isOn: $store.settings.loopEnabled)
            Toggle("Autoplay Next Video", isOn: $store.settings.autoplayEnabled)
            Divider()
            Button(model.usesEmbed ? "Switch to Direct Player" : "Switch to YouTube Player") { model.switchPlayer() }
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Playback options")
    }

    @ViewBuilder private func directOptions(_ vm: PlaybackViewModel) -> some View {
        if !vm.availableFormats.isEmpty {
            Picker("Quality", selection: Binding(get: { vm.selectedFormat }, set: vm.selectFormat)) {
                Text("Auto").tag(nil as VideoFormat?)
                ForEach(vm.availableFormats) { Text($0.qualityLabel).tag($0 as VideoFormat?) }
            }
            .pickerStyle(.menu)
        }
        if !vm.availableCaptions.isEmpty {
            Menu("Subtitles") {
                Button("Off") { vm.selectCaption(nil) }
                Divider()
                ForEach(vm.availableCaptions) { track in
                    Button(track.name) { vm.selectCaption(track) }
                }
            }
        }
        if vm.availableAudioTracks.count > 1 {
            Menu("Audio Track") {
                ForEach(vm.availableAudioTracks) { track in
                    Button(track.name) { vm.selectAudioTrack(track) }
                }
            }
        }
    }
}

// MARK: - Panel

private struct MacWatchPanel: View {
    enum Tab: String, Hashable { case about, upNext, comments, chapters, queue }

    /// In narrow windows the panel also carries the video's details.
    let showsAbout: Bool
    @Environment(MacAppModel.self) private var model
    @State private var tab: Tab = .upNext

    private var tabs: [(Tab, String)] {
        var tabs: [(Tab, String)] = [(.upNext, "Up Next"), (.comments, "Comments")]
        if showsAbout { tabs.insert((.about, "About"), at: 0) }
        if !model.chapters.isEmpty { tabs.append((.chapters, "Chapters")) }
        if model.isPlayingFromQueue { tabs.append((.queue, "Queue")) }
        return tabs
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $tab) {
                ForEach(tabs, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if showsAbout { tab = .about } }
        // Chapters and Queue only exist for some videos.
        .onChange(of: tabs.map(\.0)) { _, available in
            if !available.contains(tab) { tab = available[0] }
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .about:
            ScrollView { MacVideoDetails().padding(16) }
        case .upNext:
            let videos = model.visible(model.relatedVideos)
            if videos.isEmpty {
                ProgressView().controlSize(.small)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(videos) { video in
                            Button { model.play(video) } label: { MacVideoRow(video: video) }
                                .buttonStyle(.plain)
                                .macVideoActions(video)
                        }
                    }
                    .padding(12)
                }
            }
        case .comments:
            commentsList.task(id: model.currentVideo?.id) { model.loadComments() }
        case .chapters:
            MacChapterList()
        case .queue:
            List { MacQueueRows(thumbnailWidth: 96) }.listStyle(.plain)
        }
    }

    @ViewBuilder private var commentsList: some View {
        if let comments = model.comments, !comments.comments.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(comments.comments) { CommentRowView(comment: $0) }
                }
                .padding(16)
            }
            // Timestamps in comments are smarttube://seek links.
            .environment(
                \.openURL,
                OpenURLAction { url in
                    guard url.scheme == "smarttube", url.host == "seek", let seconds = Double(url.lastPathComponent)
                    else { return .systemAction }
                    model.seek(to: seconds)
                    return .handled
                })
        } else if model.comments?.isLoading == true {
            ProgressView().controlSize(.small)
        } else {
            ContentUnavailableView("No Comments", systemImage: "bubble.left.and.bubble.right")
        }
    }
}

/// Separate view: it reads the playback position, which changes several times a second.
private struct MacChapterList: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        let time = model.currentTime
        let current = model.chapters.last { $0.startTime <= time + 0.5 }?.id
        List(model.chapters) { chapter in
            Button {
                model.seek(to: chapter.startTime)
            } label: {
                HStack {
                    Text(chapter.title).fontWeight(chapter.id == current ? .semibold : .regular)
                    Spacer()
                    Text(formatDuration(chapter.startTime)).monospacedDigit().foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(chapter.id == current ? Color.accentColor.opacity(0.15) : nil)
        }
        .listStyle(.plain)
    }
}

// MARK: - Mini player

struct MacMiniPlayer: View {
    @Environment(MacAppModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            MacPlayerSurface(placement: .mini)
                .frame(width: 320, height: 180)
                .overlay {
                    // Covers the player so a click expands it rather than reaching the embed.
                    Color.black.opacity(isHovering ? 0.35 : 0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { model.showWatchPage() }
                }
                .overlay(alignment: .topLeading) {
                    if isHovering {
                        Button("Close", systemImage: "xmark") { model.closePlayer() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(.black.opacity(0.6), in: Circle())
                            .padding(8)
                            .help("Stop and close")
                    }
                }
                .onHover { isHovering = $0 }
            MacMiniProgress()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.currentTitle).font(.callout.weight(.medium)).lineLimit(1)
                    Text(model.currentVideo?.channelTitle ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(model.isPlaying ? "Pause" : "Play", systemImage: model.isPlaying ? "pause.fill" : "play.fill") {
                    model.togglePlayPause()
                }
                Button("Next", systemImage: "forward.end.fill") { model.playNext() }.disabled(!model.hasNext)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(12)
        }
        .frame(width: 320)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator) }
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mini player")
    }
}

private struct MacMiniProgress: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        ProgressView(value: min(model.currentTime, max(model.duration, 1)), total: max(model.duration, 1))
            .progressViewStyle(.linear)
            .controlSize(.mini)
            .labelsHidden()
            .frame(height: 3)
    }
}
#endif
