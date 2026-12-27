#if os(macOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - Shared page pieces

/// Scrolling page with standard margins, a loading state and an empty state.
struct MacPage<Content: View, Empty: View>: View {
    let isLoading: Bool
    let isEmpty: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let empty: Empty

    var body: some View {
        if isEmpty {
            Group {
                if isLoading { ProgressView() } else { empty }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    content
                    if isLoading { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                }
                .padding(.vertical, 20)
            }
        }
    }
}

struct MacRefreshButton: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("Refresh", systemImage: "arrow.clockwise", action: action)
                .keyboardShortcut("r")
                .help("Refresh (⌘R)")
        }
    }
}

struct MacSignInPrompt: View {
    let title: String
    let message: String
    @Environment(MacAppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "person.crop.circle")
        } description: {
            Text(message)
        } actions: {
            Button("Sign In") { model.showSignIn = true }.buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Home

struct MacHomeView: View {
    /// Videos above the Shorts shelf. 12 fills whole rows at 2, 3, 4 and 6 columns.
    private static let leadingCount = 12

    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth

    var body: some View {
        let home = model.home
        let videos = model.visible(home.homeRegularVideos)
        let shorts = model.settings.settings.hideShorts ? [] : model.visible(home.homeShortsVideos)
        MacPage(isLoading: home.isLoadingAny || home.sections.contains { $0.isLoadingMore }, isEmpty: videos.isEmpty) {
            MacVideoGrid(videos: Array(videos.prefix(Self.leadingCount))).padding(.horizontal, 20)
            if !shorts.isEmpty {
                Text("Shorts").font(.title2.bold()).padding(.horizontal, 20)
                MacShortsShelf(videos: shorts) { home.loadNextShortsPage() }
            }
            MacVideoGrid(videos: Array(videos.dropFirst(Self.leadingCount)), loadMore: { home.loadMoreMerged() })
                .padding(.horizontal, 20)
        } empty: {
            ContentUnavailableView {
                Label("Nothing to Show", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your connection, then try again.")
            } actions: {
                Button("Try Again") { home.load() }
            }
        }
        .navigationTitle("Home")
        .toolbar { MacRefreshButton { home.load() } }
        .task(id: auth.accessToken != nil) {
            await home.updateAuthToken(auth.accessToken)
            home.refreshIfStale()
        }
    }
}

// MARK: - Any other feed

struct MacFeedView: View {
    let type: BrowseSection.SectionType
    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth

    var body: some View {
        let feed = model.feed(type)
        let all = feed.videoGroups.flatMap(\.videos)
        // History and Watch Later are the person's own lists, so feed preferences don't apply.
        let isPersonal = type == .history || type == .watchLater
        let videos = isPersonal ? all.uniqued() : model.visible(all)
        MacPage(isLoading: feed.isLoading, isEmpty: videos.isEmpty) {
            MacVideoGrid(videos: videos) { video in
                if video.playlistId == video.id {
                    model.path.append(.playlist(id: video.id, title: video.title))
                } else {
                    model.play(video)
                }
            } loadMore: {
                if let last = all.last { feed.loadMoreIfNeeded(lastVideo: last) }
            }
            .padding(.horizontal, 20)
        } empty: {
            emptyState(feed)
        }
        .navigationTitle(type.defaultTitle)
        .toolbar { MacRefreshButton { feed.loadContent(refresh: true, source: "macRefresh") } }
        .task(id: auth.accessToken != nil) {
            if feed.videoGroups.isEmpty || auth.accessToken == nil {
                await feed.updateAuthToken(auth.accessToken)
                if auth.accessToken == nil { feed.loadContent(refresh: true, source: "macOpen") }
            } else {
                feed.refreshIfStale()
            }
        }
    }

    @ViewBuilder private func emptyState(_ feed: BrowseViewModel) -> some View {
        if !auth.isSignedIn, type == .subscriptions {
            MacSignInPrompt(
                title: "No Subscriptions Yet",
                message: "Sign in to see your subscriptions, or open a channel and choose Follow to keep track of it on this Mac."
            )
        } else if !auth.isSignedIn, feed.isAuthRequired || type == .watchLater {
            MacSignInPrompt(title: "Sign In to See \(type.defaultTitle)", message: "This list comes from your YouTube account.")
        } else if let error = feed.error {
            ContentUnavailableView {
                Label("Couldn't Load \(type.defaultTitle)", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button("Try Again") { feed.loadContent(refresh: true, source: "macRetry") }
            }
        } else {
            ContentUnavailableView("No Videos", systemImage: "play.rectangle")
        }
    }
}

extension [Video] {
    func uniqued() -> [Video] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Search

struct MacSearchView: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        let search = model.search
        let videos = search.results.uniqued()
        MacPage(isLoading: search.isLoading, isEmpty: videos.isEmpty) {
            MacVideoGrid(videos: videos, loadMore: { search.loadMore() }).padding(.horizontal, 20)
        } empty: {
            if let error = search.error {
                ContentUnavailableView(
                    "Search Failed", systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription))
            } else {
                ContentUnavailableView.search
            }
        }
        .navigationTitle("Search Results")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: filter(\.sortOrder)) {
                        ForEach(SearchFilter.SortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Upload Date", selection: filter(\.uploadDate)) {
                        ForEach(SearchFilter.UploadDate.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Type", selection: filter(\.type)) {
                        ForEach(SearchFilter.VideoType.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Duration", selection: filter(\.duration)) {
                        ForEach(SearchFilter.Duration.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Divider()
                    Button("Reset Filters") { search.applyFilter(.default) }.disabled(search.filter.isDefault)
                } label: {
                    Label(
                        "Filter",
                        systemImage: search.filter.isDefault
                            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .help("Filter results")
            }
        }
    }

    private func filter<Value>(_ keyPath: WritableKeyPath<SearchFilter, Value>) -> Binding<Value> {
        let search = model.search
        return Binding(
            get: { search.filter[keyPath: keyPath] },
            set: { value in
                var updated = search.filter
                updated[keyPath: keyPath] = value
                search.applyFilter(updated)
            })
    }
}

// MARK: - Channel

struct MacChannelView: View {
    let channelID: String
    @Environment(MacAppModel.self) private var model
    @Environment(SettingsStore.self) private var store
    @State private var channelVM: ChannelViewModel?
    @State private var showShorts = false
    @Environment(AuthService.self) private var auth
    @State private var isSubscribed = false

    var body: some View {
        Group {
            if let vm = channelVM { page(vm) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .navigationTitle(channelVM?.channel?.title ?? "Channel")
        .task(id: channelID) {
            if channelVM == nil {
                let vm = ChannelViewModel(api: model.api)
                vm.load(channelId: channelID)
                channelVM = vm
            }
        }
        .task(id: channelVM?.channel?.id) {
            guard let id = channelVM?.channel?.id else { return }
            // The sidebar list is quick but can miss channels that haven't posted lately, so also ask YouTube.
            isSubscribed = isListed(id)
            guard auth.isSignedIn, !model.isRemoved(id) else { return }
            if let answer = try? await model.api.fetchIsSubscribed(channelId: id), !Task.isCancelled {
                isSubscribed = answer || isListed(id)
            }
        }
        .onChange(of: model.channels.map(\.id)) { old, new in
            guard let id = channelVM?.channel?.id else { return }
            if new.contains(id) || new.contains(channelID) {
                isSubscribed = true
            } else if old.contains(id) || old.contains(channelID) || model.isRemoved(id) || model.isRemoved(channelID) {
                isSubscribed = false
            }
        }
    }

    private func page(_ vm: ChannelViewModel) -> some View {
        let videos = showShorts ? vm.shorts.uniqued() : model.visible(vm.videos.filter { !$0.isShort })
        return MacPage(isLoading: vm.isLoading, isEmpty: vm.channel == nil) {
            if let channel = vm.channel { header(channel, hasShorts: !vm.shorts.isEmpty) }
            MacVideoGrid(videos: videos, loadMore: { if !showShorts { vm.loadMore() } }).padding(.horizontal, 20)
        } empty: {
            ContentUnavailableView {
                Label("Couldn't Load Channel", systemImage: "exclamationmark.triangle")
            } description: {
                Text(vm.error?.localizedDescription ?? "Try again in a moment.")
            } actions: {
                Button("Try Again") { vm.load(channelId: channelID) }
            }
        }
        .toolbar { MacRefreshButton { vm.load(channelId: channelID) } }
    }

    private func header(_ channel: Channel, hasShorts: Bool) -> some View {
        HStack(spacing: 16) {
            MacAvatar(url: channel.thumbnailURL, size: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(channel.title).font(.largeTitle.bold()).lineLimit(1)
                if let count = channel.subscriberCount, !count.isEmpty {
                    Text(count).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if hasShorts {
                Picker("Show", selection: $showShorts) {
                    Text("Videos").tag(false)
                    Text("Shorts").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if isSubscribed {
                Button(auth.isSignedIn ? "Subscribed" : "Following", systemImage: "checkmark") {
                    model.channelToRemove = channel
                }
                .help(auth.isSignedIn ? "Unsubscribe from this channel" : "Unfollow this channel")
            } else {
                Button(auth.isSignedIn ? "Subscribe" : "Follow", systemImage: "plus") {
                    Task { if await model.subscribe(to: channel) { isSubscribed = true } }
                }
                .help(
                    auth.isSignedIn
                        ? "Subscribe with your YouTube account"
                        : "Keep this channel in your sidebar on this Mac")
            }
            Menu("More", systemImage: "ellipsis") {
                Toggle(
                    "Skip Sponsors on This Channel",
                    isOn: Binding(
                        get: { store.settings.sponsorBlockExcludedChannels[channel.id] == nil },
                        set: { store.settings.sponsorBlockExcludedChannels[channel.id] = $0 ? nil : channel.title }
                    ))
                if store.settings.blockedChannels[channel.id] != nil {
                    Button("Show in Feeds Again") { store.settings.blockedChannels[channel.id] = nil }
                }
                if let url = URL(string: "https://www.youtube.com/channel/\(channel.id)") {
                    Link("Open in Browser", destination: url)
                }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 20)
    }

    private func isListed(_ id: String) -> Bool {
        model.channels.contains { $0.id == id || $0.id == channelID }
    }
}

// MARK: - Playlist

struct MacPlaylistView: View {
    let playlistID: String
    let title: String
    @Environment(MacAppModel.self) private var model
    @State private var playlistVM: PlaylistViewModel?

    var body: some View {
        let videos = playlistVM?.videos ?? []
        Group {
            if videos.isEmpty {
                if playlistVM?.isLoading ?? true {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = playlistVM?.error {
                    ContentUnavailableView(
                        "Couldn't Load Playlist", systemImage: "exclamationmark.triangle",
                        description: Text(error.localizedDescription))
                } else {
                    ContentUnavailableView("No Videos", systemImage: "music.note.list")
                }
            } else {
                List {
                    ForEach(Array(videos.enumerated()), id: \.offset) { index, video in
                        MacVideoRow(video: video, index: index + 1, isCurrent: model.currentVideo?.id == video.id)
                            .onTapGesture(count: 2) { model.playList(videos, startingAt: index) }
                            .macVideoActions(video)
                            .onAppear { playlistVM?.loadMoreIfNeeded(lastVideo: video) }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Play", systemImage: "play.fill") { model.playList(videos) }
                    .help("Play all")
                Button("Shuffle", systemImage: "shuffle") { model.playList(videos.shuffled()) }
                    .help("Shuffle")
            }
            MacRefreshButton { playlistVM?.load(playlistId: playlistID, refresh: true) }
        }
        .task(id: playlistID) {
            let vm = playlistVM ?? PlaylistViewModel(api: model.api)
            playlistVM = vm
            vm.load(playlistId: playlistID)
        }
    }
}

// MARK: - Queue

struct MacQueueView: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        Group {
            if model.queue.isEmpty {
                ContentUnavailableView(
                    "Queue Is Empty", systemImage: "list.triangle",
                    description: Text("Right-click a video and choose Play Next or Add to Queue."))
            } else {
                List { MacQueueRows() }.listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .navigationTitle("Queue")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear Queue", systemImage: "trash") { model.clearQueue() }
                    .disabled(model.queue.isEmpty)
                    .help("Clear queue")
            }
        }
        .task { await model.refreshLibrary() }
    }
}

struct MacQueueRows: View {
    var thumbnailWidth: CGFloat = 128
    @Environment(MacAppModel.self) private var model

    var body: some View {
        ForEach(Array(model.queue.enumerated()), id: \.element.id) { index, video in
            MacVideoRow(
                video: video, index: index + 1, thumbnailWidth: thumbnailWidth,
                isCurrent: model.isPlayingFromQueue && model.currentVideo?.id == video.id
            )
            .onTapGesture(count: 2) { model.playQueueItem(at: index) }
            .contextMenu {
                Button("Play") { model.playQueueItem(at: index) }
                Button("Remove from Queue") { model.removeQueueItem(at: index) }
                Divider()
                Button("Copy Link") { model.copyLink(video) }
            }
        }
        .onMove { model.moveQueueItems(from: $0, to: $1) }
        .onDelete { offsets in
            if let index = offsets.first { model.removeQueueItem(at: index) }
        }
    }
}

// MARK: - RSS

struct MacRSSView: View {
    @Environment(MacAppModel.self) private var model
    @State private var rss = RSSFeedsViewModel()
    @State private var showAdd = false
    @State private var showManage = false

    var body: some View {
        let videos = model.visible(rss.videos)
        MacPage(isLoading: rss.isLoading, isEmpty: videos.isEmpty) {
            MacVideoGrid(videos: videos).padding(.horizontal, 20)
        } empty: {
            ContentUnavailableView {
                Label("No RSS Feeds", systemImage: "dot.radiowaves.up.forward")
            } description: {
                Text("Add a YouTube channel's RSS feed to see its videos here.")
            } actions: {
                Button("Add Feed…") { showAdd = true }
            }
        }
        .navigationTitle("RSS Feeds")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add Feed", systemImage: "plus") { showAdd = true }.help("Add feed")
                Button("Manage Feeds", systemImage: "list.bullet") { showManage = true }.help("Manage feeds")
            }
            MacRefreshButton { rss.load() }
        }
        .sheet(isPresented: $showAdd, onDismiss: { rss.load() }) {
            AddRSSFeedView().frame(width: 440, height: 340)
        }
        .sheet(isPresented: $showManage, onDismiss: { rss.load() }) {
            ManageRSSFeedsView().frame(width: 480, height: 440)
        }
        .task { rss.load() }
    }
}
#endif
