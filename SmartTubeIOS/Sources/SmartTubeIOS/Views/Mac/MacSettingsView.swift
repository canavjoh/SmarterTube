#if os(macOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacSettingsView

public struct MacSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @State private var isUnlocked = false

    public init() {}

    public var body: some View {
        Group {
            if let hash = store.settings.settingsPINHash, !isUnlocked {
                SettingsPINLockView(expectedHash: hash) { isUnlocked = true }
            } else {
                TabView {
                    GeneralPane().tabItem { Label("General", systemImage: "gearshape") }
                    PlaybackPane().tabItem { Label("Playback", systemImage: "play.rectangle") }
                    FeedsPane().tabItem { Label("Feeds", systemImage: "square.grid.2x2") }
                    SponsorBlockPane().tabItem { Label("SponsorBlock", systemImage: "forward.end") }
                    AccountPane().tabItem { Label("Account", systemImage: "person.crop.circle") }
                }
            }
        }
        .frame(width: 520, height: 460)
        .onDisappear { isUnlocked = false }
    }
}

private struct GeneralPane: View {
    @Environment(SettingsStore.self) private var store
    @AppStorage(MacGridMetrics.key) private var thumbnailWidth = MacGridMetrics.defaultWidth
    @State private var pinSheet: ParentalControlsMode?
    @State private var confirmReset = false

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $store.settings.themeName) {
                    ForEach(AppSettings.ThemeName.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Accent color", selection: $store.settings.accentColor) {
                    ForEach(AppSettings.AccentColorChoice.allCases, id: \.self) { choice in
                        Label { Text(choice.displayName) } icon: { choice.swatch }.tag(choice)
                    }
                }
                Slider(value: $thumbnailWidth, in: MacGridMetrics.range) {
                    Text("Thumbnail size")
                } minimumValueLabel: {
                    Text("Small").font(.caption)
                } maximumValueLabel: {
                    Text("Large").font(.caption)
                }
                Toggle("High-resolution thumbnails", isOn: $store.settings.highResThumbnails)
            }
            Section {
                if store.settings.settingsPINHash == nil {
                    Button("Set a PIN…") { pinSheet = .set }
                } else {
                    Button("Change PIN…") { pinSheet = .change }
                    Button("Remove PIN…", role: .destructive) { pinSheet = .remove }
                }
            } footer: {
                Text("A PIN is asked for each time Settings opens.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Reset All Settings…", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $pinSheet) { ParentalControlsSheet(mode: $0) }
        .confirmationDialog("Reset all settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { store.reset() }
        } message: {
            Text("Your account, history and followed channels aren't affected.")
        }
    }
}

private struct PlaybackPane: View {
    @Environment(SettingsStore.self) private var store
    @Environment(MacAppModel.self) private var model

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Player", selection: $store.settings.useTOSPlayerOnMac) {
                    Text("YouTube player").tag(true)
                    Text("Direct player").tag(false)
                }
            } footer: {
                Text(
                    "The YouTube player is the most reliable, and YouTube may show ads in it. The direct player has no ads and adds quality choice and Picture in Picture, but some videos may not open. The change applies to the next video."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section("Playback") {
                Picker("Speed", selection: Binding(get: { store.settings.playbackSpeed }, set: model.setSpeed)) {
                    ForEach(AppSettings.availableSpeeds, id: \.self) { Text(MacAppModel.speedLabel($0)).tag($0) }
                }
                Picker("Skip back", selection: $store.settings.seekBackSeconds) { seekOptions }
                Picker("Skip forward", selection: $store.settings.seekForwardSeconds) { seekOptions }
                Toggle("Autoplay next video", isOn: $store.settings.autoplayEnabled)
                Toggle("Loop video", isOn: $store.settings.loopEnabled)
            }
            Section("Direct Player") {
                Picker("Quality", selection: $store.settings.preferredQuality) {
                    ForEach(AppSettings.VideoQuality.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Picker("Video size", selection: $store.settings.videoGravityMode) {
                    Text("Fit").tag(AppSettings.VideoGravityMode.fit)
                    Text("Fill").tag(AppSettings.VideoGravityMode.fill)
                }
                Toggle("Prefer H.264", isOn: $store.settings.preferH264)
            }
        }
        .formStyle(.grouped)
    }

    private var seekOptions: some View {
        ForEach(AppSettings.availableSeekOptions, id: \.self) { Text("\($0) seconds").tag($0) }
    }
}

private struct FeedsPane: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Hide") {
                Toggle("Shorts", isOn: $store.settings.hideShorts)
                Toggle("Live Shorts", isOn: $store.settings.hideLiveShorts)
                Toggle("Upcoming premieres", isOn: $store.settings.hideVideoPremieres)
                Toggle("Videos you've watched", isOn: $store.settings.hideWatchedVideos)
                if store.settings.hideWatchedVideos {
                    Stepper(
                        "Counts as watched at \(Int(store.settings.hideWatchedThreshold * 100))%",
                        value: $store.settings.hideWatchedThreshold, in: 0.5...1, step: 0.05)
                }
            }
            Section {
                Toggle("Use DeArrow titles and thumbnails", isOn: $store.settings.deArrowEnabled)
            } footer: {
                Text("Replaces clickbait with titles and thumbnails suggested by the community.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Recommendations for this Mac only", isOn: $store.settings.perDeviceRecommendationsEnabled)
            }
            if !store.settings.blockedChannels.isEmpty {
                Section("Channels You've Hidden") {
                    ForEach(store.settings.blockedChannels.sorted { $0.value < $1.value }, id: \.key) { id, title in
                        LabeledContent(title) {
                            Button("Show Again") { store.settings.blockedChannels[id] = nil }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SponsorBlockPane: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Skip sponsored segments", isOn: $store.settings.sponsorBlockEnabled)
            } footer: {
                Text("Segments are submitted by the SponsorBlock community.").font(.caption).foregroundStyle(.secondary)
            }
            if store.settings.sponsorBlockEnabled {
                Section("Segments") {
                    ForEach(SponsorSegment.Category.allCases, id: \.self) { category in
                        Picker(
                            selection: Binding(
                                get: { store.settings.sponsorAction(for: category) },
                                set: { store.settings.sponsorBlockActions[category] = $0 })
                        ) {
                            Text("Skip").tag(AppSettings.SponsorBlockAction.skip)
                            Text("Ask").tag(AppSettings.SponsorBlockAction.showToast)
                            Text("Play").tag(AppSettings.SponsorBlockAction.nothing)
                        } label: {
                            Label {
                                Text(category.displayName)
                            } icon: {
                                Circle().fill(category.color).frame(width: 10, height: 10)
                            }
                        }
                    }
                }
                if !store.settings.sponsorBlockExcludedChannels.isEmpty {
                    Section("Never Skip On") {
                        ForEach(
                            store.settings.sponsorBlockExcludedChannels.sorted { $0.value < $1.value }, id: \.key
                        ) { id, title in
                            LabeledContent(title) {
                                Button("Remove") { store.settings.sponsorBlockExcludedChannels[id] = nil }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AccountPane: View {
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @State private var showSignIn = false
    @State private var showSwitcher = false

    var body: some View {
        @Bindable var store = store
        Form {
            Section("YouTube") {
                if auth.isSignedIn {
                    LabeledContent {
                        Button("Sign Out") { auth.signOut() }
                    } label: {
                        HStack {
                            MacAvatar(url: auth.accountAvatarURL, size: 32)
                            Text(auth.accountName ?? "Signed in")
                        }
                    }
                    LabeledContent("Channel") {
                        Button(auth.activeChannel?.name ?? "Choose…") { showSwitcher = true }
                    }
                } else {
                    LabeledContent("Not signed in") {
                        Button("Sign In…") { showSignIn = true }
                    }
                }
            }
            Section {
                Picker("Watch history", selection: $store.settings.historyState) {
                    Text("On").tag(AppSettings.HistoryState.enabled)
                    Text("Off").tag(AppSettings.HistoryState.disabled)
                }
                if !LocalWatchHistoryStore.shared.entries.isEmpty {
                    Button("Clear History on This Mac", role: .destructive) { LocalWatchHistoryStore.shared.clear() }
                }
            } header: {
                Text("History")
            } footer: {
                Text("History is kept on this Mac and reported to your YouTube account when you're signed in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showSignIn) { MacSignInSheet() }
        .sheet(isPresented: $showSwitcher) {
            NavigationStack {
                ChannelSwitcherView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showSwitcher = false } }
                    }
            }
            .frame(width: 380, height: 360)
        }
        .onChange(of: auth.isSignedIn) { _, signedIn in if signedIn { showSignIn = false } }
    }
}
#endif
