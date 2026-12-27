#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacGridMetrics

/// Thumbnail width for every grid, set with the View menu or the toolbar slider.
enum MacGridMetrics {
    static let key = "mac.thumbnailWidth"
    static let defaultWidth = 260.0
    static let range = 180.0...440.0
    static let step = 40.0

    static func columns(width: Double) -> [GridItem] {
        [GridItem(.adaptive(minimum: width, maximum: width * 1.6), spacing: 18, alignment: .top)]
    }
}

// MARK: - MacVideoGrid

struct MacVideoGrid: View {
    let videos: [Video]
    var onSelect: ((Video) -> Void)?
    var loadMore: (() -> Void)?
    @AppStorage(MacGridMetrics.key) private var width = MacGridMetrics.defaultWidth
    @Environment(MacAppModel.self) private var model

    var body: some View {
        LazyVGrid(columns: MacGridMetrics.columns(width: width), alignment: .leading, spacing: 24) {
            ForEach(videos) { video in
                MacVideoCard(video: video) { onSelect?(video) ?? model.play(video) }
                    .onAppear {
                        if video.id == videos.last?.id { loadMore?() }
                    }
            }
        }
    }
}

// MARK: - MacVideoCard

struct MacVideoCard: View {
    let video: Video
    let action: () -> Void
    @Environment(MacAppModel.self) private var model
    @State private var isHovering = false

    /// Playlist cards reuse `Video` with the playlist's own ID.
    private var isPlaylist: Bool { video.playlistId == video.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 8) {
                    MacThumbnail(video: video)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            if isHovering {
                                Image(systemName: isPlaylist ? "list.and.film" : "play.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white)
                                    .padding(14)
                                    .background(.black.opacity(0.6), in: Circle())
                                    .transition(.opacity)
                            }
                        }
                    Text(model.displayTitle(for: video))
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A separate button, so clicking the name opens the channel rather than the video.
            if !video.channelTitle.isEmpty { MacChannelLink(video: video) }
            if let details = video.macDetails {
                Text(details).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
        .task(id: isHovering) { if isHovering { await prefetch() } }
        .help(model.displayTitle(for: video))
        .macVideoActions(video, enabled: !isPlaylist)
        .accessibilityIdentifier("video.card.\(video.id)")
    }

    /// Fetches details for a video the pointer rests on. Nothing is prefetched just for being
    /// on screen: a Mac window shows dozens of cards at once.
    private func prefetch() async {
        guard !isPlaylist else { return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        await VideoPreloadCache.shared.prefetch(
            videoId: video.id, sponsorCategories: model.settings.settings.activeSponsorCategories,
            authToken: model.auth.accessToken, priority: .userFocused)
    }
}

// MARK: - MacVideoRow

/// Compact row for Up Next, playlists and the queue.
struct MacVideoRow: View {
    let video: Video
    var index: Int?
    var thumbnailWidth: CGFloat = 128
    var isCurrent = false
    @Environment(MacAppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let index {
                Group {
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                    } else {
                        Text("\(index)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.callout)
                .frame(width: 28)
                .frame(maxHeight: .infinity)
            }
            MacThumbnail(video: video, cornerRadius: 6)
                .frame(width: thumbnailWidth, height: thumbnailWidth * 9 / 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.displayTitle(for: video))
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Text(video.channelTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let details = video.macDetails {
                    Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - MacShortsShelf

struct MacShortsShelf: View {
    let videos: [Video]
    var loadMore: (() -> Void)?
    @Environment(MacAppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(videos) { video in
                    Button {
                        model.play(video)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            MacThumbnail(video: video, portrait: true)
                                .frame(width: 140, height: 249)
                            Text(model.displayTitle(for: video))
                                .font(.callout.weight(.medium))
                                .lineLimit(2)
                                .frame(width: 140, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .macVideoActions(video)
                    .onAppear { if video.id == videos.last?.id { loadMore?() } }
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.never)
        .frame(height: 296)
    }
}

// MARK: - MacThumbnail

struct MacThumbnail: View {
    let video: Video
    var cornerRadius: CGFloat = 10
    var portrait = false
    @Environment(SettingsStore.self) private var store
    @State private var attempt = 0

    private var candidates: [URL] {
        var urls: [URL?] = []
        // The saved picture of a download, so it shows without a connection.
        if let file = video.thumbnailURL, file.isFileURL { urls.append(file) }
        if store.settings.deArrowEnabled, let time = video.deArrowThumbnailTimestamp {
            urls.append(URL(string: "https://i.ytimg.com/vi/\(video.id)/\(Int(time)).jpg"))
        }
        if portrait { urls.append(video.portraitThumbnailURL) }
        let isPlaylist = video.playlistId == video.id
        if store.settings.highResThumbnails, !isPlaylist, !portrait { urls.append(video.maxResThumbnailURL) }
        urls.append(video.thumbnailURL)
        if !isPlaylist { urls += video.thumbnailFallbackURLs }
        return urls.compactMap { $0 }
    }

    var body: some View {
        let urls = candidates
        Color.secondary.opacity(0.15)
            .overlay {
                if attempt < urls.count {
                    AsyncImage(url: urls[attempt]) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            Color.clear.onAppear { attempt += 1 }
                        }
                    }
                    .id(attempt)
                } else {
                    Image(systemName: "play.rectangle").font(.title).foregroundStyle(.tertiary)
                }
            }
            .overlay(alignment: .bottomTrailing) { badge }
            .overlay(alignment: .bottom) {
                if let progress = video.watchProgress, progress > 0 {
                    GeometryReader { geometry in
                        Rectangle().fill(.red).frame(width: geometry.size.width * min(progress, 1))
                    }
                    .frame(height: 3)
                    .background(.black.opacity(0.4))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onChange(of: video.id) { attempt = 0 }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var badge: some View {
        if video.isLive {
            label("LIVE").background(.red, in: RoundedRectangle(cornerRadius: 4)).padding(6)
        } else if !video.formattedDuration.isEmpty, !portrait {
            label(video.formattedDuration)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4)).padding(6)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
    }
}

// MARK: - Small pieces

struct MacAvatar: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// Channel name that opens the channel, underlined on hover like a link.
struct MacChannelLink: View {
    let video: Video
    @Environment(MacAppModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        let id = video.channelId ?? ""
        Button {
            model.openChannel(id: id)
        } label: {
            Text(video.channelTitle)
                .font(.subheadline)
                .foregroundStyle(isHovering ? .primary : .secondary)
                .underline(isHovering)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .disabled(id.isEmpty)
        .onHover { isHovering = $0 && !id.isEmpty }
    }
}

extension Video {
    /// Like `shareURL`, but tells our browser extension not to send the video straight back here.
    var browserURL: URL? { URL(string: "https://www.youtube.com/watch?v=\(id)#browser") }

    /// "1.2M views · 3 days ago"
    var macDetails: String? {
        var parts: [String] = []
        if !formattedViewCount.isEmpty { parts.append(formattedViewCount) }
        if isUpcoming, let publishedAt {
            parts.append("Premieres \(publishedAt.formatted(date: .abbreviated, time: .shortened))")
        } else if !isLive {
            if let publishedTimeText, !publishedTimeText.isEmpty {
                parts.append(publishedTimeText)
            } else if let publishedAt {
                parts.append(publishedAt.formatted(.relative(presentation: .named)))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Context menu and drag

extension View {
    func macVideoActions(_ video: Video, enabled: Bool = true) -> some View {
        modifier(MacVideoActions(video: video, enabled: enabled))
    }
}

private struct MacVideoActions: ViewModifier {
    let video: Video
    let enabled: Bool
    @State private var pickingPlaylist = false
    @Environment(MacAppModel.self) private var model

    func body(content: Content) -> some View {
        if enabled {
            content
                .contextMenu { MacVideoMenu(video: video, pickPlaylist: { pickingPlaylist = true }) }
                .draggable(video.shareURL ?? URL(fileURLWithPath: "/"))
                .sheet(isPresented: $pickingPlaylist) {
                    PlaylistPickerSheet(
                        mode: .copy, video: video, sourcePlaylistId: video.playlistId, api: model.api
                    ) { result in
                        switch result {
                        case .success(let playlist): model.toast = "Added to \(playlist.title)"
                        case .failure(let error): model.toast = error.localizedDescription
                        }
                    }
                    .frame(width: 380, height: 460)
                }
        } else {
            content
        }
    }
}

struct MacVideoMenu: View {
    let video: Video
    let pickPlaylist: () -> Void
    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Play") { model.play(video) }
        Button("Play Next") { model.enqueue(video, next: true) }
        Button("Add to Queue") { model.enqueue(video, next: false) }
        Divider()
        MacDownloadMenuItems(video: video)
        if auth.isSignedIn {
            if video.playlistId == "WL" {
                Button("Remove from Watch Later") { removeFromWatchLater() }
            } else {
                Button("Save to Watch Later") { model.saveToWatchLater(video) }
            }
            Button("Add to Playlist…", action: pickPlaylist)
            Divider()
        }
        if let id = video.channelId, !id.isEmpty {
            Button("Go to Channel") { model.openChannel(id: id) }
        }
        if let url = video.shareURL {
            Button("Open in Browser") { openURL(video.browserURL ?? url) }
            Button("Copy Link") { model.copyLink(video) }
            ShareLink("Share…", item: url)
        }
        if auth.isSignedIn {
            Divider()
            Button("Not Interested") { notInterested() }
            if let id = video.channelId, !id.isEmpty {
                Button("Don't Recommend Channel") { blockChannel(id) }
            }
        }
    }

    private func removeFromWatchLater() {
        guard let entry = video.setVideoId ?? WatchLaterMembershipStore.shared.setVideoId(for: video.id) else {
            model.toast = "This video can't be removed right now. Refresh the list and try again."
            return
        }
        Task {
            do {
                try await model.api.removeFromWatchLater(setVideoId: entry)
                WatchLaterMembershipStore.shared.markRemoved(video.id)
                model.toast = "Removed from Watch Later"
            } catch {
                model.toast = error.localizedDescription
            }
        }
    }

    private func notInterested() {
        Task {
            if let token = video.notInterestedToken {
                try? await model.api.sendFeedback(token: token)
            } else {
                try? await model.api.sendFeedbackForVideo(videoId: video.id, iconType: "NOT_INTERESTED")
            }
        }
        NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
    }

    private func blockChannel(_ id: String) {
        Task {
            if let token = video.hideChannelToken {
                try? await model.api.sendFeedback(token: token)
            } else {
                try? await model.api.sendFeedbackForVideo(videoId: video.id, iconType: "BLOCK_CHANNEL")
            }
        }
        model.settings.settings.blockedChannels[id] = video.channelTitle
        NotificationCenter.default.post(name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": id])
    }
}

extension MacAppModel {
    func saveToWatchLater(_ video: Video) {
        Task {
            do {
                let entry = try await api.addToWatchLater(videoId: video.id)
                WatchLaterMembershipStore.shared.markSaved(video, setVideoId: entry)
                toast = "Saved to Watch Later"
            } catch {
                toast = error.localizedDescription
            }
        }
    }

    func copyLink(_ video: Video) {
        guard let url = video.shareURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        toast = "Link copied"
    }
}
#endif
