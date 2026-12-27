#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacRootView
//
// The Mac window: source-list sidebar, toolbar search, a navigation stack for content, and the
// mini player. Full-screen video is drawn above all of it.

struct MacRootView: View {
    @Environment(MacAppModel.self) private var model
    @Environment(BrowseViewModel.self) private var browse
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth

    var body: some View {
        @Bindable var model = model
        @Bindable var search = model.search
        ZStack {
            NavigationSplitView(columnVisibility: $model.columnVisibility) {
                MacSidebar()
                    .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 320)
            } detail: {
                MacDetailView()
            }
            .searchable(
                text: $search.query, isPresented: $model.isSearchPresented, placement: .toolbar,
                prompt: "Search or paste a link"
            )
            .searchSuggestions {
                if search.query.isEmpty {
                    ForEach(search.filteredHistory.prefix(8), id: \.query) { entry in
                        Label(entry.query, systemImage: AppSymbol.clock).searchCompletion(entry.query)
                    }
                } else {
                    ForEach(search.suggestions.prefix(8), id: \.self) { suggestion in
                        Label(suggestion, systemImage: AppSymbol.search).searchCompletion(suggestion)
                    }
                }
            }
            .onSubmit(of: .search) { model.submitSearch() }

            if model.placement == .fullScreen {
                MacPlayerSurface(placement: .fullScreen)
                    .background(.black)
                    .ignoresSafeArea()
            }
        }
        .toolbar(model.isVideoFullScreen ? .hidden : .automatic, for: .windowToolbar)
        .frame(minWidth: 760, minHeight: 480)
        .toast(message: $model.toast)
        .background(MacWindowReader { model.window = $0 })
        .sheet(isPresented: $model.showSignIn) {
            MacSignInSheet()
        }
        .modifier(MacUnsubscribeDialog())
        .modifier(MacNowPlaying())
        .onAppear { model.installKeyMonitor() }
        .onChange(of: search.query) { _, _ in model.openLinkFromSearchField() }
        .task(id: search.query) { await search.updateSuggestions(for: search.query) }
        .task(id: auth.accessToken) {
            model.applyCredentials()
            await model.refreshLibrary()
        }
        .onChange(of: auth.isSignedIn) { _, signedIn in
            if signedIn { model.showSignIn = false }
        }
        .onChange(of: browse.deepLinkedVideo, initial: true) { _, video in
            guard let video else { return }
            browse.deepLinkedVideo = nil
            model.play(video)
        }
        .onChange(of: model.embedError) { _, error in model.handleEmbedError(error) }
        .onChange(of: playbackPreferences) { _, _ in model.applySettings() }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let id = note.userInfo?["channelId"] as? String, !id.isEmpty else { return }
            model.openChannel(id: id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            Task { await model.refreshLibrary() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
            model.windowWillExitFullScreen(note.object as? NSWindow)
        }
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSearch)) { note in
            guard let query = note.userInfo?["query"] as? String else { return }
            model.search.query = query
            model.submitSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSection)) { note in
            guard let raw = note.userInfo?["section"] as? String,
                let type = BrowseSection.SectionType(rawValue: raw)
            else { return }
            model.show(.section(type))
        }
    }

    /// The preferences a running player reads. `AppSettings` isn't Equatable.
    private var playbackPreferences: [String] {
        let s = store.settings
        return [
            "\(s.loopEnabled)", "\(s.autoplayEnabled)", "\(s.historyState)", "\(s.sponsorBlockEnabled)",
            s.sponsorBlockActions.map { "\($0.key.rawValue)=\($0.value.rawValue)" }.sorted().joined(),
            "\(s.seekBackSeconds)", "\(s.seekForwardSeconds)",
        ]
    }
}

// MARK: - Unsubscribe confirmation

private struct MacUnsubscribeDialog: ViewModifier {
    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                auth.isSignedIn
                    ? "Unsubscribe from \(model.channelToRemove?.title ?? "")?"
                    : "Unfollow \(model.channelToRemove?.title ?? "")?",
                isPresented: Binding(
                    get: { model.channelToRemove != nil }, set: { if !$0 { model.channelToRemove = nil } }),
                presenting: model.channelToRemove
            ) { channel in
                Button(auth.isSignedIn ? "Unsubscribe" : "Unfollow", role: .destructive) {
                    Task { await model.unsubscribe(from: channel) }
                }
            } message: { _ in
                Text(
                    auth.isSignedIn
                        ? "This changes your YouTube account, so it applies everywhere you use YouTube."
                        : "The channel is removed from your sidebar on this Mac.")
            }
    }
}

// MARK: - Detail column

private struct MacDetailView: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            root
                .id(model.selection)
                .navigationDestination(for: MacAppModel.Route.self) { route in
                    Group {
                        switch route {
                        case .watch: MacWatchView()
                        case .channel(let id): MacChannelView(channelID: id)
                        case .playlist(let id, let title): MacPlaylistView(playlistID: id, title: title)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Pushed pages are transparent by default and show the page underneath.
                    .background(Color(nsColor: .windowBackgroundColor))
                }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.placement == .mini {
                MacMiniPlayer()
                    .padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.placement)
    }

    @ViewBuilder private var root: some View {
        switch model.selection ?? .section(.home) {
        case .section(.home): MacHomeView()
        case .section(let type): MacFeedView(type: type)
        case .search: MacSearchView()
        case .queue: MacQueueView()
        case .rss: MacRSSView()
        case .downloads: MacDownloadsView()
        case .channel(let id, _): MacChannelView(channelID: id)
        case .playlist(let id, let title): MacPlaylistView(playlistID: id, title: title)
        }
    }
}

// MARK: - Sidebar

private struct MacSidebar: View {
    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @AppStorage("mac.sidebar.explore") private var showExplore = true
    @AppStorage("mac.sidebar.playlists") private var showPlaylists = true
    @AppStorage("mac.sidebar.channels") private var showChannels = true

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                row(.section(.home), "Home", "house")
                row(.section(.subscriptions), "Subscriptions", "rectangle.stack.badge.play")
                if !store.settings.hideShorts { row(.section(.shorts), "Shorts", "bolt") }
            }
            Section("Library") {
                row(.section(.history), "History", "clock.arrow.circlepath")
                if auth.isSignedIn { row(.section(.watchLater), "Watch Later", "clock") }
                row(.queue, "Queue", "list.triangle").badge(model.queue.count)
                row(.rss, "RSS Feeds", "dot.radiowaves.up.forward")
                row(.downloads, "Downloads", "arrow.down.circle").badge(model.downloads.activeCount)
            }
            Section("Explore", isExpanded: $showExplore) {
                row(.section(.music), "Music", "music.note")
                row(.section(.gaming), "Gaming", "gamecontroller")
                row(.section(.news), "News", "newspaper")
                row(.section(.live), "Live", "dot.radiowaves.left.and.right")
                row(.section(.sports), "Sports", "sportscourt")
            }
            if !model.playlists.isEmpty {
                Section("Playlists", isExpanded: $showPlaylists) {
                    ForEach(model.playlists.filter { $0.id != "WL" }) { playlist in
                        row(
                            .playlist(id: playlist.id, title: playlist.title), playlist.title,
                            playlist.id == "LL" ? "hand.thumbsup" : "music.note.list")
                    }
                }
            }
            if !model.channels.isEmpty {
                Section("Channels", isExpanded: $showChannels) {
                    ForEach(model.channels) { channel in
                        Label {
                            Text(channel.title).lineLimit(1)
                        } icon: {
                            MacAvatar(url: channel.thumbnailURL, size: 18)
                        }
                        .tag(MacAppModel.SidebarItem.channel(id: channel.id, title: channel.title))
                        .contextMenu {
                            Button("Open Channel") { model.show(.channel(id: channel.id, title: channel.title)) }
                            Divider()
                            Button(auth.isSignedIn ? "Unsubscribe…" : "Unfollow…", role: .destructive) {
                                model.channelToRemove = channel
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { MacAccountBar() }
    }

    private func row(_ item: MacAppModel.SidebarItem, _ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).lineLimit(1).tag(item)
    }
}

private struct MacAccountBar: View {
    @Environment(MacAppModel.self) private var model
    @Environment(AuthService.self) private var auth

    var body: some View {
        Group {
            if auth.isSignedIn {
                Menu {
                    SettingsLink { Text("Account Settings…") }
                    Divider()
                    Button("Sign Out") { auth.signOut() }
                } label: {
                    HStack(spacing: 8) {
                        MacAvatar(url: auth.accountAvatarURL, size: 22)
                        Text(auth.accountName ?? "Account").lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
            } else {
                Button {
                    model.showSignIn = true
                } label: {
                    Label("Sign In", systemImage: "person.crop.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Sign in

struct MacSignInSheet: View {
    var body: some View {
        SignInView().frame(width: 460, height: 660)
    }
}

// MARK: - Window access

/// Reports the hosting `NSWindow`, which SwiftUI doesn't expose.
struct MacWindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onChange?(window)
        }
    }
}
#endif
