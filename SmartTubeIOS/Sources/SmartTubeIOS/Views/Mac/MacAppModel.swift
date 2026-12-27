#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacAppModel
//
// Navigation and playback state for the Mac interface.
//
// Playback is owned here rather than by a view, so a video keeps playing while the person
// browses: leaving the watch page moves the same player into the mini player. Exactly one
// `Placement` is active at a time and only that place renders the player surface.

@MainActor
@Observable
public final class MacAppModel {

    // MARK: Navigation types

    enum SidebarItem: Hashable {
        case section(BrowseSection.SectionType)
        case search
        case queue
        case rss
        case downloads
        case channel(id: String, title: String)
        case playlist(id: String, title: String)
    }

    enum Route: Hashable {
        case watch
        case channel(id: String)
        case playlist(id: String, title: String)
    }

    enum Engine {
        /// YouTube's own embedded player.
        case embed(TOSPlayerViewModel)
        /// Direct streams in a native AVKit player.
        case direct(PlaybackViewModel)
    }

    enum Placement {
        case none, watch, mini, fullScreen
    }

    // MARK: Navigation state

    var selection: SidebarItem? = .section(.home) {
        didSet { if selection != oldValue { path = [] } }
    }
    var path: [Route] = []
    var columnVisibility: NavigationSplitViewVisibility = .automatic
    var isSearchPresented = false
    var showSignIn = false
    var toast: String?

    // MARK: Library

    private(set) var playlists: [PlaylistInfo] = []
    private(set) var channels: [Channel] = []
    private(set) var queue: [Video] = []
    /// The channel the person asked to unsubscribe from, until they confirm.
    var channelToRemove: Channel?
    /// YouTube's channel list can lag behind a change, so removed channels stay hidden this session.
    private var removedChannelIDs: Set<String> = []

    // MARK: Playback state

    private(set) var engine: Engine?
    private(set) var isVideoFullScreen = false
    private var requestedVideo: Video?
    private var watchHistory: [Video] = []
    private var seenVideoIDs: Set<String> = []
    /// Videos the person switched, or whose embed failed. They keep that player this session.
    private var playerOverrides: [String: Bool] = [:]

    // MARK: Dependencies

    let api: InnerTubeAPI
    let settings: SettingsStore
    let auth: AuthService
    let search: SearchViewModel
    let home: HomeViewModel
    let downloads: MacDownloads
    @ObservationIgnored private var feeds: [BrowseSection.SectionType: BrowseViewModel] = [:]
    @ObservationIgnored private lazy var directPlayer = PlaybackViewModel(api: api)
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private var windowWasFullScreen = false

    public init(api: InnerTubeAPI, settings: SettingsStore, auth: AuthService) {
        self.api = api
        self.settings = settings
        self.auth = auth
        self.search = SearchViewModel(api: api)
        self.home = HomeViewModel(api: api)
        self.downloads = MacDownloads(api: api, settings: settings)
    }

    func feed(_ type: BrowseSection.SectionType) -> BrowseViewModel {
        if let existing = feeds[type] { return existing }
        let feed = BrowseViewModel(api: api, initialSection: BrowseSection(type: type))
        feed.setSettingsProvider(settings)
        feeds[type] = feed
        return feed
    }

    // MARK: - Navigation

    func show(_ item: SidebarItem) {
        selection = item
        path = []
    }

    func openChannel(id: String) {
        guard path.last != .channel(id: id) else { return }
        path.append(.channel(id: id))
    }

    func submitSearch() {
        let text = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if openLinkFromSearchField() { return }
        show(.search)
        search.search()
    }

    /// Plays the link in the search field, if that's what it holds. Called on every change, so a
    /// pasted link opens without pressing Return.
    @discardableResult
    func openLinkFromSearchField() -> Bool {
        guard let id = Self.videoID(inPasted: search.query) else { return false }
        search.query = ""
        isSearchPresented = false
        play(Video(id: id, title: "", channelTitle: ""))
        return true
    }

    /// The video a pasted link points to. Accepts links without "https://" and links copied
    /// along with other text, such as a shared message.
    nonisolated static func videoID(inPasted text: String) -> String? {
        for word in text.split(whereSeparator: \.isWhitespace) {
            let link = word.trimmingCharacters(in: CharacterSet(charactersIn: "<>()[]\"'.,"))
            let full = link.contains("://") ? link : "https://\(link)"
            if let url = URL(string: full), let id = YouTubeLinkHandler.videoID(from: url) { return id }
        }
        return nil
    }

    func openLinkFromClipboard() {
        guard let id = Self.videoID(inPasted: NSPasteboard.general.string(forType: .string) ?? "") else {
            toast = "There's no YouTube link on the clipboard"
            return
        }
        play(Video(id: id, title: "", channelTitle: ""))
    }

    // MARK: - Library

    func refreshLibrary() async {
        queue = await CurrentQueueStore.shared.videos
        let local = await LocalSubscriptionStore.shared.allChannels().map { $0.toChannel() }
        guard auth.accessToken != nil else {
            playlists = []
            channels = local.filter { !removedChannelIDs.contains($0.id) }
            return
        }
        async let remotePlaylists = try? api.fetchUserPlaylists()
        async let remoteChannels = try? api.fetchSubscribedChannels()
        playlists = await remotePlaylists ?? playlists
        let remote = await remoteChannels ?? []
        let remoteIDs = Set(remote.map(\.id))
        channels = (remote + local.filter { !remoteIDs.contains($0.id) }).filter { !removedChannelIDs.contains($0.id) }
    }

    // MARK: - Subscriptions

    /// Subscribes on the YouTube account, or follows on this Mac when signed out.
    func subscribe(to channel: Channel) async -> Bool {
        do {
            if auth.isSignedIn {
                try await api.subscribe(channelId: channel.id)
            } else {
                await LocalSubscriptionStore.shared.follow(
                    LocalChannel(id: channel.id, title: channel.title, thumbnailURL: channel.thumbnailURL))
            }
        } catch {
            toast = "Couldn't subscribe: \(error.localizedDescription)"
            return false
        }
        removedChannelIDs.remove(channel.id)
        if !channels.contains(where: { $0.id == channel.id }) { channels.append(channel) }
        toast = "\(auth.isSignedIn ? "Subscribed to" : "Following") \(channel.title)"
        return true
    }

    /// Removes a channel from the YouTube account's subscriptions and from those followed on this Mac.
    func unsubscribe(from channel: Channel) async {
        do {
            if auth.isSignedIn { try await api.unsubscribe(channelId: channel.id) }
        } catch {
            toast = "Couldn't unsubscribe: \(error.localizedDescription)"
            return
        }
        await LocalSubscriptionStore.shared.unfollow(channelId: channel.id)
        // The sidebar can list the same channel by its @handle instead of its ID.
        let listed = channels.filter { $0.id == channel.id || $0.title == channel.title }.map(\.id)
        removedChannelIDs.formUnion([channel.id] + listed)
        channels.removeAll { removedChannelIDs.contains($0.id) }
        toast = "\(auth.isSignedIn ? "Unsubscribed from" : "Unfollowed") \(channel.title)"
        feeds[.subscriptions]?.loadContent(refresh: true, source: "macUnsubscribe")
    }

    func isRemoved(_ channelID: String) -> Bool { removedChannelIDs.contains(channelID) }

    // MARK: - Queue

    var isPlayingFromQueue: Bool { currentVideo?.playlistId == CurrentQueueStore.playlistID }

    func enqueue(_ video: Video, next: Bool) {
        Task {
            let store = CurrentQueueStore.shared
            if let current = currentVideo, !isPlayingFromQueue {
                // Put the playing video at the head of the queue so "next" continues from it.
                let rest = await store.videos.filter { $0.id != current.id && $0.id != video.id }
                await store.replaceAll(with: next ? [current, video] + rest : [current] + rest + [video])
                tagCurrentVideo(queueIndex: 0)
            } else if next {
                await store.insertNext(video, afterIndex: currentVideo?.playlistIndex ?? -1)
            } else {
                await store.append(video)
            }
            queue = await store.videos
            toast = next ? "Playing next" : "Added to queue"
        }
    }

    func playList(_ videos: [Video], startingAt index: Int = 0) {
        guard !videos.isEmpty else { return }
        Task {
            await CurrentQueueStore.shared.replaceAll(with: videos)
            queue = await CurrentQueueStore.shared.videos
            if let video = await CurrentQueueStore.shared.videoAt(index: index) { play(video) }
        }
    }

    func playQueueItem(at index: Int) {
        Task {
            if let video = await CurrentQueueStore.shared.videoAt(index: index) { play(video) }
        }
    }

    func removeQueueItem(at index: Int) {
        Task {
            await CurrentQueueStore.shared.remove(at: index)
            await syncQueue()
        }
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
        Task {
            await CurrentQueueStore.shared.move(from: source, to: destination)
            await syncQueue()
        }
    }

    func clearQueue() {
        Task {
            await CurrentQueueStore.shared.clear()
            await syncQueue()
        }
    }

    /// Re-reads the queue and keeps the playing video's position in it correct after an edit.
    private func syncQueue() async {
        queue = await CurrentQueueStore.shared.videos
        guard isPlayingFromQueue, let current = currentVideo else { return }
        tagCurrentVideo(queueIndex: queue.firstIndex { $0.id == current.id })
    }

    private func tagCurrentVideo(queueIndex: Int?) {
        let playlistID = queueIndex == nil ? nil : CurrentQueueStore.playlistID
        requestedVideo?.playlistId = playlistID
        requestedVideo?.playlistIndex = queueIndex
        switch engine {
        case .embed(let vm):
            vm.playlistId = playlistID
            vm.playlistIndex = queueIndex
        case .direct(let vm):
            vm.currentVideo?.playlistId = playlistID
            vm.currentVideo?.playlistIndex = queueIndex
            if queueIndex != nil { vm.hasNext = true }
        case nil:
            break
        }
    }

    // MARK: - Opening videos

    func play(_ video: Video) {
        if video.id == currentVideo?.id {
            showWatchPage()
            return
        }
        if let current = currentVideo { watchHistory.append(current) }
        start(video)
        showWatchPage()
    }

    func showWatchPage() {
        guard engine != nil, path.last != .watch else { return }
        // Return to an existing watch page instead of stacking a second one.
        if let index = path.lastIndex(of: .watch) {
            path = Array(path[...index])
        } else {
            path.append(.watch)
        }
    }

    private func start(_ requested: Video) {
        resumeTask?.cancel()
        var video = requested
        // Play the saved copy of a downloaded video, wherever it was opened from.
        video.localFileURL = downloads.entry(for: video.id)?.fileURL
        requestedVideo = video
        seenVideoIDs.insert(video.id)
        let useEmbed = (playerOverrides[video.id] ?? settings.settings.useTOSPlayerOnMac) && !video.isDownloaded
        if useEmbed { startEmbed(video) } else { startDirect(video) }
    }

    private func startEmbed(_ video: Video) {
        endCurrentEngine(keepingDirect: false)
        let vm = TOSPlayerViewModel(
            videoId: video.id, title: video.title, channelId: video.channelId, channelTitle: video.channelTitle,
            thumbnailURL: video.thumbnailURL, playlistId: video.playlistId, playlistIndex: video.playlistIndex,
            api: api)
        vm.seenVideoIds = seenVideoIDs
        vm.setNavigationContext(hasPrevious: !watchHistory.isEmpty)
        vm.updateSettings(settings.settings)
        vm.onPlayNext = { [weak self] next in self?.advance(to: next) }
        vm.onPlayPrevious = { [weak self] in self?.goToPreviousVideo() }
        engine = .embed(vm)

        let token = auth.accessToken
        let sapisid = auth.sapisid
        resumeTask = Task { [weak vm] in
            await vm?.prepareAuthentication(token: token, sapisid: sapisid)
            let saved = await VideoStateStore.shared.state(for: video.id)?.position ?? 0
            guard saved > 1 else { return }
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let vm else { return }
                if vm.isReady {
                    vm.seekTo(saved)
                    return
                }
            }
        }
    }

    private func startDirect(_ video: Video) {
        endCurrentEngine(keepingDirect: true)
        let vm = directPlayer
        vm.updateSettings(settings.settings)
        vm.updateAuthToken(auth.accessToken)
        vm.updateSAPISID(auth.sapisid)
        vm.load(video: video)
        vm.setPlaybackSpeed(settings.settings.playbackSpeed)
        engine = .direct(vm)
    }

    private func endCurrentEngine(keepingDirect: Bool) {
        switch engine {
        case .embed(let vm):
            vm.pause()
            vm.saveProgress()
            vm.cancel()
            vm.onPlayNext = nil
            vm.onPlayPrevious = nil
        case .direct(let vm):
            if !keepingDirect { vm.stop() }
        case nil:
            break
        }
        engine = nil
    }

    private func advance(to video: Video) {
        if let current = requestedVideo { watchHistory.append(current) }
        start(video)
    }

    /// Reopens the current video in the other player at the same position.
    func switchPlayer() {
        guard let video = currentVideo else { return }
        let position = currentTime
        let wasEmbed = usesEmbed
        playerOverrides[video.id] = !wasEmbed
        requestedVideo = video
        if wasEmbed { startDirect(video) } else { startEmbed(video) }
        guard position > 5 else { return }
        Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(250))
                guard currentVideo?.id == video.id else { return }
                if duration > 0 {
                    seek(to: position)
                    return
                }
            }
        }
    }

    /// The embed can't play some videos (embedding disabled, sign-in checks). Those switch to
    /// the direct player automatically.
    func handleEmbedError(_ error: TOSPlayerError?) {
        guard let error, error.isFatal, let video = requestedVideo, usesEmbed else { return }
        playerOverrides[video.id] = false
        startDirect(video)
        toast = "YouTube's player couldn't open this video, so it's playing directly"
    }

    func closePlayer() {
        resumeTask?.cancel()
        if isVideoFullScreen { exitVideoFullScreen() }
        endCurrentEngine(keepingDirect: false)
        requestedVideo = nil
        watchHistory = []
        seenVideoIDs = []
        path.removeAll { $0 == .watch }
    }

    // MARK: - Playback facade

    var usesEmbed: Bool {
        if case .embed = engine { return true }
        return false
    }

    var embedError: TOSPlayerError? {
        if case .embed(let vm) = engine { return vm.playerError }
        return nil
    }

    var currentVideo: Video? {
        switch engine {
        case .embed: return requestedVideo
        case .direct(let vm): return vm.currentVideo ?? requestedVideo
        case nil: return nil
        }
    }

    /// Links opened by URL start with no title; the direct player fills one in once loaded.
    var currentTitle: String {
        if case .direct(let vm) = engine, let title = vm.playerInfo?.video.title, !title.isEmpty { return title }
        guard let video = currentVideo else { return "" }
        return video.title.isEmpty ? "YouTube Video" : displayTitle(for: video)
    }

    var currentDescription: String? {
        if case .direct(let vm) = engine, let text = vm.playerInfo?.video.description { return text }
        return currentVideo?.description
    }

    var isPlaying: Bool {
        switch engine {
        case .embed(let vm): return vm.playerState == .playing || vm.playerState == .buffering
        case .direct(let vm): return vm.isPlaying
        case nil: return false
        }
    }

    var currentTime: Double {
        switch engine {
        case .embed(let vm): return vm.currentTime
        case .direct(let vm): return vm.currentTime
        case nil: return 0
        }
    }

    var duration: Double {
        switch engine {
        case .embed(let vm): return vm.duration
        case .direct(let vm): return vm.duration
        case nil: return 0
        }
    }

    var relatedVideos: [Video] {
        switch engine {
        case .embed(let vm): return vm.relatedVideos
        case .direct(let vm): return vm.relatedVideos
        case nil: return []
        }
    }

    var chapters: [Chapter] {
        switch engine {
        case .embed(let vm): return vm.chapters
        case .direct(let vm): return vm.chapters
        case nil: return []
        }
    }

    var likeStatus: LikeStatus {
        switch engine {
        case .embed(let vm): return vm.likeStatus
        case .direct(let vm): return vm.likeStatus
        case nil: return .none
        }
    }

    var comments: CommentsController? {
        switch engine {
        case .embed(let vm): return vm.comments
        case .direct(let vm): return vm.comments
        case nil: return nil
        }
    }

    var hasNext: Bool {
        switch engine {
        case .embed(let vm): return vm.hasNext
        case .direct(let vm): return vm.hasNext
        case nil: return false
        }
    }

    var hasPrevious: Bool {
        switch engine {
        case .embed: return !watchHistory.isEmpty
        case .direct(let vm): return vm.hasPrevious
        case nil: return false
        }
    }

    var sleepTimerMinutes: Int? {
        switch engine {
        case .embed(let vm): return vm.sleepTimerMinutes
        case .direct(let vm): return vm.sleepTimerMinutes
        case nil: return nil
        }
    }

    func togglePlayPause() {
        switch engine {
        case .embed(let vm): isPlaying ? vm.pause() : vm.play()
        case .direct(let vm): vm.togglePlayPause()
        case nil: break
        }
    }

    func seek(to seconds: Double) {
        switch engine {
        case .embed(let vm): vm.seekTo(seconds)
        case .direct(let vm): vm.seek(to: seconds)
        case nil: break
        }
    }

    func seekBackward() { seek(by: -Double(settings.settings.seekBackSeconds)) }
    func seekForward() { seek(by: Double(settings.settings.seekForwardSeconds)) }

    private func seek(by delta: Double) {
        switch engine {
        case .embed(let vm): vm.seekRelative(delta)
        case .direct(let vm): vm.seekRelative(seconds: delta)
        case nil: break
        }
    }

    func toggleMute() {
        switch engine {
        case .embed(let vm): vm.toggleMute()
        case .direct(let vm): vm.player.isMuted.toggle()
        case nil: break
        }
    }

    func playNext() {
        switch engine {
        case .embed(let vm): vm.playNext()
        case .direct(let vm): vm.playNext()
        case nil: break
        }
    }

    func playPrevious() {
        if case .direct(let vm) = engine { vm.playPrevious() } else { goToPreviousVideo() }
    }

    private func goToPreviousVideo() {
        guard let previous = watchHistory.popLast() else { return }
        start(previous)
    }

    func setSpeed(_ speed: Double) {
        settings.settings.playbackSpeed = speed
        switch engine {
        case .embed(let vm): vm.setPlaybackRate(speed)
        case .direct(let vm): vm.setPlaybackSpeed(speed)
        case nil: break
        }
    }

    func stepSpeed(by offset: Int) {
        let speeds = AppSettings.availableSpeeds
        let current = speeds.firstIndex { abs($0 - settings.settings.playbackSpeed) < 0.01 } ?? 3
        let index = min(max(current + offset, 0), speeds.count - 1)
        setSpeed(speeds[index])
        toast = "Speed \(Self.speedLabel(speeds[index]))"
    }

    static func speedLabel(_ speed: Double) -> String {
        speed == 1 ? "Normal" : "\(speed.formatted(.number.precision(.fractionLength(0...2))))×"
    }

    func setSleepTimer(minutes: Int?) {
        switch engine {
        case .embed(let vm): vm.setSleepTimer(minutes: minutes)
        case .direct(let vm): vm.setSleepTimer(minutes: minutes)
        case nil: break
        }
    }

    func like() {
        switch engine {
        case .embed(let vm): vm.like()
        case .direct(let vm): vm.like()
        case nil: break
        }
    }

    func dislike() {
        switch engine {
        case .embed(let vm): vm.dislike()
        case .direct(let vm): vm.dislike()
        case nil: break
        }
    }

    func loadComments() {
        guard let id = currentVideo?.id else { return }
        comments?.load(videoId: id)
    }

    /// Pushes preference changes into whichever player is running.
    func applySettings() {
        switch engine {
        case .embed(let vm): vm.updateSettings(settings.settings)
        case .direct(let vm): vm.updateSettings(settings.settings)
        case nil: break
        }
    }

    func applyCredentials() {
        switch engine {
        case .embed(let vm):
            vm.updateAuthToken(auth.accessToken)
            vm.updateSAPISID(auth.sapisid)
        case .direct(let vm):
            vm.updateAuthToken(auth.accessToken)
            vm.updateSAPISID(auth.sapisid)
        case nil:
            break
        }
    }

    // MARK: - SponsorBlock prompts

    enum SponsorPrompt {
        case offerSkip(SponsorSegment)
        case skipped(SponsorSegment)
    }

    var sponsorPrompt: SponsorPrompt? {
        switch engine {
        case .embed(let vm):
            if let segment = vm.currentToastSegment { return .offerSkip(segment) }
            if let segment = vm.recentAutoSkip { return .skipped(segment) }
            return nil
        case .direct(let vm):
            return vm.currentToastSegment.map { .offerSkip($0) }
        case nil:
            return nil
        }
    }

    func acceptSponsorPrompt() {
        switch (engine, sponsorPrompt) {
        case (.embed(let vm), .offerSkip(let segment)):
            vm.seekTo(segment.end)
            vm.currentToastSegment = nil
        case (.embed(let vm), .skipped):
            vm.undoAutoSkip()
        case (.direct(let vm), .offerSkip):
            vm.skipToastSegment()
        default:
            break
        }
    }

    // MARK: - Placement and full screen

    var placement: Placement {
        guard engine != nil else { return .none }
        if isVideoFullScreen { return .fullScreen }
        return path.last == .watch ? .watch : .mini
    }

    func toggleVideoFullScreen() {
        isVideoFullScreen ? exitVideoFullScreen() : enterVideoFullScreen()
    }

    private func enterVideoFullScreen() {
        guard engine != nil else { return }
        windowWasFullScreen = window?.styleMask.contains(.fullScreen) ?? false
        isVideoFullScreen = true
        if !windowWasFullScreen { window?.toggleFullScreen(nil) }
    }

    func exitVideoFullScreen() {
        guard isVideoFullScreen else { return }
        isVideoFullScreen = false
        if !windowWasFullScreen, window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
    }

    /// The window left full screen by other means (green button, Mission Control).
    func windowWillExitFullScreen(_ exiting: NSWindow?) {
        if exiting === window { isVideoFullScreen = false }
    }

    func toggleTheater() {
        columnVisibility = columnVisibility == .detailOnly ? .automatic : .detailOnly
    }

    // MARK: - Keyboard
    //
    // YouTube's single-key shortcuts. They can't be menu key equivalents, because a menu would
    // swallow the same keys while someone types in the search field.

    func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection([.command, .option, .control]).rawValue
            let characters = event.charactersIgnoringModifiers ?? ""
            let handled = MainActor.assumeIsolated {
                self?.handleKey(code: keyCode, modifiers: modifiers, characters: characters) ?? false
            }
            return handled ? nil : event
        }
    }

    private func handleKey(code: UInt16, modifiers: UInt, characters: String) -> Bool {
        guard let window, NSApp.keyWindow === window, window.attachedSheet == nil,
            !(window.firstResponder is NSText)
        else { return false }
        // Command-V outside a text field plays a copied YouTube link.
        if modifiers == NSEvent.ModifierFlags.command.rawValue, characters.lowercased() == "v" {
            openLinkFromClipboard()
            return true
        }
        guard modifiers == 0, engine != nil else { return false }
        switch code {
        case 49:  // Space
            togglePlayPause()
            return true
        case 53:  // Escape
            guard isVideoFullScreen else { return false }
            exitVideoFullScreen()
            return true
        case 123 where placement != .mini:  // Left arrow
            seekBackward()
            return true
        case 124 where placement != .mini:  // Right arrow
            seekForward()
            return true
        default:
            break
        }
        switch characters {
        case "k", "K": togglePlayPause()
        case "j", "J": seek(by: -10)
        case "l", "L": seek(by: 10)
        case "f", "F": toggleVideoFullScreen()
        case "t", "T": toggleTheater()
        case "m", "M": toggleMute()
        case "N": playNext()
        case "P": playPrevious()
        case "<": stepSpeed(by: -1)
        case ">": stepSpeed(by: 1)
        case let digit where digit.count == 1 && placement != .mini && duration > 0:
            guard let value = Int(digit) else { return false }
            seek(to: duration * Double(value) / 10)
        default: return false
        }
        return true
    }

    // MARK: - Display helpers

    func displayTitle(for video: Video) -> String {
        if settings.settings.deArrowEnabled, let title = video.deArrowTitle { return title }
        return video.title
    }

    /// Applies the feed preferences and removes duplicates, which would break grid identity.
    func visible(_ videos: [Video]) -> [Video] {
        Self.filter(videos, settings: settings.settings)
    }

    nonisolated static func filter(_ videos: [Video], settings: AppSettings) -> [Video] {
        var seen = Set<String>()
        return videos.filter { video in
            if settings.hideShorts && video.isShort { return false }
            if settings.hideLiveShorts && video.isLive && video.isShort { return false }
            if settings.hideVideoPremieres && video.isUpcoming { return false }
            if settings.hideWatchedVideos && video.isWatched(threshold: settings.hideWatchedThreshold) { return false }
            if let channel = video.channelId, settings.blockedChannels[channel] != nil { return false }
            return seen.insert(video.id).inserted
        }
    }
}
#endif
