import Combine
import Foundation

@MainActor
public final class AppStore: ObservableObject {
    private static let themeDefaultsKey = "ytm_mobile_next_theme"
    private static let manualOfflineDefaultsKey = "ytm_mobile_next_manual_offline"
    private static let showTranslationDefaultsKey = "ytm_mobile_next_show_translation"
    private static let showRomajiDefaultsKey = "ytm_mobile_next_show_romaji"
    private static let languageDefaultsKey = "ytm_mobile_next_language"
    private static let guestExpiresAtDefaultsKey = "ytm_mobile_next_guest_expires_at"

    // MARK: - Core Subsystems

    public let client = YTMClient()
    public let audio = AudioPlayerManager()
    public let offline = OfflineManager()
    public let lyricsManager = LyricsManager()
    public let network = NetworkMonitor()
    public let effects = AudioEffectsManager()
    public let connect = ConnectClient()
    public let listenTogether = ListenTogetherClient()
    public let scrobble = ScrobbleManager()
    public let discordRPC = DiscordRPCManager()

    // MARK: - Published Playback State

    @Published public private(set) var currentTrack: Track?
    @Published public private(set) var currentAudioFormat: AudioFormatInfo?
    @Published public private(set) var bestPartSeconds: Double?
    @Published public private(set) var isLoadingBestPart: Bool = false
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var isBuffering: Bool = false
    @Published public private(set) var position: TimeInterval = 0
    @Published public private(set) var duration: TimeInterval = 0
    @Published public private(set) var queue: [Track] = []
    @Published public private(set) var currentIndex: Int = -1
    @Published public var shuffle: Bool = false
    @Published public var repeatMode: RepeatMode = .off

    // MARK: - Published Lyrics State

    @Published public private(set) var lyrics: LyricsData?
    @Published public private(set) var isLoadingLyrics: Bool = false
    @Published public var showTranslation: Bool = true {
        didSet {
            UserDefaults.standard.set(showTranslation, forKey: Self.showTranslationDefaultsKey)
        }
    }
    @Published public var showRomaji: Bool = false {
        didSet {
            UserDefaults.standard.set(showRomaji, forKey: Self.showRomajiDefaultsKey)
        }
    }
    @Published public private(set) var currentLyricSource: LyricSource = .auto
    @Published public var currentTimingOverride: LyricTimingOverride = LyricTimingOverride()
    @Published public private(set) var betterLyricsLastVerified: String = ""
    @Published public private(set) var betterLyricsHealthy: Bool = true

    // MARK: - Published Catalog & Library State

    @Published public private(set) var homeShelves: [HomeShelf] = []
    @Published public private(set) var isLoadingHome: Bool = false
    @Published public private(set) var exploreShelves: [HomeShelf] = []
    @Published public private(set) var isLoadingExplore: Bool = false
    @Published public private(set) var searchResults: SearchResults = SearchResults()
    @Published public private(set) var isSearching: Bool = false
    @Published public private(set) var libraryPlaylists: [PlaylistSummary] = []
    @Published public private(set) var isLoadingLibrary: Bool = false
    @Published public private(set) var favorites: [Track] = []
    @Published public private(set) var recents: [Track] = []
    @Published public private(set) var localPlaylists: [LocalPlaylist] = []
    @Published public private(set) var listeningHistory: [ListeningRecord] = []

    // MARK: - Published Offline & Network State

    @Published public private(set) var downloadedIds: Set<String> = []
    @Published public private(set) var activeDownloadIds: Set<String> = []
    @Published public private(set) var batchProgress: BatchDownloadProgress = BatchDownloadProgress()
    @Published public private(set) var isOffline: Bool = false
    @Published public private(set) var isWeakNetwork: Bool = false
    @Published public var manualOfflineMode: Bool = false {
        didSet {
            UserDefaults.standard.set(manualOfflineMode, forKey: Self.manualOfflineDefaultsKey)
            recomputeNetworkFlags()
        }
    }

    // MARK: - Published Account, Theme, Language & Toast State

    @Published public private(set) var signedIn: Bool = false
    @Published public private(set) var isGuestSession: Bool = false
    @Published public private(set) var guestExpiresAt: Date?
    @Published public private(set) var accountProfile: AccountProfile = AccountProfile()
    @Published public var proxyConfig: ProxyConfig = ProxyConfig()
    @Published public var language: AppLanguage = .zhHans {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.languageDefaultsKey)
        }
    }
    @Published public var theme: ThemeStyle = .defaultDark {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: Self.themeDefaultsKey)
        }
    }
    @Published public var toastMessage: String?

    private var cancellables = Set<AnyCancellable>()
    private var lyricsTask: Task<Void, Never>?
    private var bestPartTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var guestExpiryTask: Task<Void, Never>?
    private var recordedHistoryTrackId: String = ""
    private var didBootstrap = false

    public init() {
        if let savedTheme = UserDefaults.standard.string(forKey: Self.themeDefaultsKey),
           let parsedTheme = ThemeStyle(rawValue: savedTheme) {
            self.theme = parsedTheme
        }
        if let savedLang = UserDefaults.standard.string(forKey: Self.languageDefaultsKey),
           let parsedLang = AppLanguage(rawValue: savedLang) {
            self.language = parsedLang
        }
        self.manualOfflineMode = UserDefaults.standard.bool(forKey: Self.manualOfflineDefaultsKey)
        if UserDefaults.standard.object(forKey: Self.showTranslationDefaultsKey) != nil {
            self.showTranslation = UserDefaults.standard.bool(forKey: Self.showTranslationDefaultsKey)
        }
        self.showRomaji = UserDefaults.standard.bool(forKey: Self.showRomajiDefaultsKey)
        let savedGuestTs = UserDefaults.standard.double(forKey: Self.guestExpiresAtDefaultsKey)
        if savedGuestTs > 0 {
            self.guestExpiresAt = Date(timeIntervalSince1970: savedGuestTs)
            self.isGuestSession = true
        }

        // Hydrate initial disk-backed state immediately
        self.favorites = offline.favorites
        self.recents = offline.recents
        self.localPlaylists = offline.localPlaylists
        self.listeningHistory = offline.listeningHistory
        self.downloadedIds = offline.downloadedIds
        self.libraryPlaylists = offline.snapshot.playlists

        bindSubsystems()
        recomputeNetworkFlags()
    }

    public func t(_ key: String) -> String {
        L10n.t(key, lang: language)
    }

    // MARK: - Subsystem Bindings

    private func bindSubsystems() {
        audio.$currentTrack.assign(to: &$currentTrack)
        audio.$currentAudioFormat.assign(to: &$currentAudioFormat)
        audio.$isPlaying.assign(to: &$isPlaying)
        audio.$isBuffering.assign(to: &$isBuffering)
        audio.$position.assign(to: &$position)
        audio.$duration.assign(to: &$duration)

        offline.$favorites.assign(to: &$favorites)
        offline.$recents.assign(to: &$recents)
        offline.$localPlaylists.assign(to: &$localPlaylists)
        offline.$listeningHistory.assign(to: &$listeningHistory)
        offline.$downloadedIds.assign(to: &$downloadedIds)
        offline.$activeDownloadIds.assign(to: &$activeDownloadIds)
        offline.$batchProgress.assign(to: &$batchProgress)

        network.$isOnline
            .combineLatest(network.$quality)
            .sink { [weak self] _, _ in
                self?.recomputeNetworkFlags()
            }
            .store(in: &cancellables)

        audio.$currentTrack
            .sink { [weak self] track in
                guard let self else { return }
                self.syncDiscordRPC(track: track, useOverrideTrack: true)
                self.prefetchBestPart(for: track)
            }
            .store(in: &cancellables)

        audio.$isPlaying
            .sink { [weak self] playing in
                guard let self else { return }
                self.effects.updatePlaybackStateForHaptics(isPlaying: playing)
                self.listenTogether.broadcastHostUpdate(
                    track: self.currentTrack,
                    position: self.position,
                    isPlaying: playing
                )
                self.syncDiscordRPC(isPlaying: playing)
            }
            .store(in: &cancellables)

        audio.$position
            .sink { [weak self] pos in
                guard let self, let track = self.currentTrack, self.isPlaying else { return }
                self.syncDiscordRPC(position: pos)
                if pos >= 30.0 && self.recordedHistoryTrackId != track.id {
                    self.recordedHistoryTrackId = track.id
                    let dur = self.duration > 0 ? self.duration : (track.durationSeconds ?? 180)
                    self.offline.recordListeningHistory(track: track, listenedDuration: dur)
                    Task { @MainActor [weak self] in
                        await self?.scrobble.scrobbleIfEligible(track: track, playedSeconds: pos, duration: dur)
                    }
                }
            }
            .store(in: &cancellables)

        effects.onAudioSettingsChanged = { [weak self] in
            guard let self else { return }
            self.audio.applyAudioSettings(
                rate: Float(self.effects.playbackSpeed),
                volume: self.effects.effectiveVolumeMultiplier
            )
            self.syncDiscordRPC()
        }
        effects.onSleepTimerFired = { [weak self] in
            self?.audio.pause()
            self?.showToast("睡眠定时结束，已暂停播放")
        }
        effects.onAlarmTriggered = { [weak self] in
            guard let self else { return }
            if self.currentTrack != nil {
                self.audio.play()
            } else if let first = self.favorites.first ?? self.recents.first ?? self.downloadedTracks().first {
                self.play(track: first)
            }
            self.showToast("定时播放闹钟已触发")
        }
        listenTogether.onRemoteSyncTrack = { [weak self] track, pos, playing in
            guard let self else { return }
            if self.currentTrack?.id != track.id {
                self.play(track: track)
            }
            if abs(self.position - pos) > 3.5 {
                self.seek(to: pos)
            }
            if playing && !self.isPlaying {
                self.audio.play()
            } else if !playing && self.isPlaying {
                self.audio.pause()
            }
        }

        // Apply initial persisted speed & volume
        audio.applyAudioSettings(
            rate: Float(effects.playbackSpeed),
            volume: effects.effectiveVolumeMultiplier
        )

        effects.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        offline.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        discordRPC.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        audio.onTrackEnded = { [weak self] in
            self?.handleTrackEnded()
        }
        audio.onRemoteNext = { [weak self] in
            self?.nextTrack()
        }
        audio.onRemotePrevious = { [weak self] in
            self?.previousTrack()
        }
        audio.onRemoteTogglePlayPause = { [weak self] in
            self?.togglePlayPause()
        }
        audio.onStreamFailure = { [weak self] track, message in
            self?.handleStreamFailure(track: track, message: message)
        }
    }

    private func recomputeNetworkFlags() {
        let offlineNow = !network.isOnline || manualOfflineMode
        isOffline = offlineNow
        isWeakNetwork = !offlineNow && network.quality == .poor
    }

    // MARK: - Lifecycle

    public func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        proxyConfig = await client.currentProxyConfig()
        betterLyricsLastVerified = await lyricsManager.lastBetterLyricsVerifyDate()
        betterLyricsHealthy = await lyricsManager.isBetterLyricsHealthy()

        await enforceGuestMidnightExpiryIfNeeded()

        signedIn = await client.isSignedIn
        if !isOffline {
            await loadHome()
            if signedIn {
                await refreshAccountAndLibrary()
            }
            await runDailyBetterLyricsCheckIfOnline()
            triggerSmartDownloadsIfEligible()
        }
    }

    public func onAppDidBecomeActive() async {
        await enforceGuestMidnightExpiryIfNeeded()
        if !isOffline {
            await runDailyBetterLyricsCheckIfOnline()
            triggerSmartDownloadsIfEligible()
        }
    }

    public func runDailyBetterLyricsCheckIfOnline(force: Bool = false) async {
        guard !isOffline else { return }
        let res = await lyricsManager.verifyBetterLyricsDailyIfNeeded(force: force)
        betterLyricsLastVerified = res.date
        betterLyricsHealthy = res.healthy
        if force {
            showToast(res.healthy ? "Better Lyrics 验证正常 (\(res.date))" : "Better Lyrics 当前不可达")
        }
    }

    public func triggerSmartDownloadsIfEligible() {
        let isWiFi = network.isOnline && !network.isExpensive && !manualOfflineMode
        offline.runSmartDownloadsIfEligible(
            isWiFiAvailable: isWiFi,
            client: client,
            lyricsManager: lyricsManager
        )
    }

    public func loadExplore(force: Bool = false) async {
        if !force && !exploreShelves.isEmpty { return }
        guard !isOffline else { return }
        isLoadingExplore = true
        defer { isLoadingExplore = false }
        let started = Date()
        do {
            let shelves = try await client.fetchExplore()
            network.reportNetworkSuccess(duration: Date().timeIntervalSince(started))
            exploreShelves = shelves
        } catch {
            network.reportNetworkFailure()
            if exploreShelves.isEmpty {
                showToast("加载探索页失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Catalog & Search

    public func loadHome(force: Bool = false) async {
        if !force && !homeShelves.isEmpty { return }
        if isOffline {
            if homeShelves.isEmpty {
                let offlineList = offline.downloadedTracks()
                if !offlineList.isEmpty {
                    homeShelves = [
                        HomeShelf(id: "offline_local", title: "离线歌曲", items: offlineList.map(HomeItem.fromTrack))
                    ]
                }
            }
            return
        }

        isLoadingHome = true
        defer { isLoadingHome = false }

        let started = Date()
        do {
            let shelves = try await client.fetchHome()
            network.reportNetworkSuccess(duration: Date().timeIntervalSince(started))
            homeShelves = shelves
        } catch {
            network.reportNetworkFailure()
            if homeShelves.isEmpty {
                showToast("加载首页失败：\(error.localizedDescription)")
            }
        }
    }

    public func search(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = SearchResults()
            return
        }

        if isOffline {
            let lower = trimmed.lowercased()
            let localMatches = offline.downloadedTracks().filter {
                $0.title.lowercased().contains(lower) || $0.artist.lowercased().contains(lower)
            }
            searchResults = SearchResults(query: trimmed, tracks: localMatches)
            return
        }

        isSearching = true
        defer { isSearching = false }

        let started = Date()
        do {
            let results = try await client.search(query: trimmed)
            network.reportNetworkSuccess(duration: Date().timeIntervalSince(started))
            searchResults = results
        } catch {
            network.reportNetworkFailure()
            showToast("搜索失败：\(error.localizedDescription)")
        }
    }

    public func clearSearch() {
        searchResults = SearchResults()
    }

    public func loadCollection(_ collection: PlaylistSummary) async throws -> CollectionDetail {
        try await loadCollection(
            browseId: collection.id,
            params: collection.browseParams,
            continuation: nil,
            titleHint: collection.title,
            subtitleHint: collection.subtitle,
            artworkHint: collection.artwork
        )
    }

    public func loadCollection(
        browseId: String,
        params: String? = nil,
        continuation: String? = nil,
        titleHint: String = "",
        subtitleHint: String = "",
        artworkHint: String = ""
    ) async throws -> CollectionDetail {
        if isOffline {
            let cached = offline.cachedCollectionTracks(for: browseId)
            return CollectionDetail(
                id: browseId,
                title: titleHint.isEmpty ? "离线歌单" : titleHint,
                subtitle: subtitleHint,
                artwork: artworkHint,
                tracks: cached
            )
        }

        let started = Date()
        do {
            let detail = try await client.fetchCollection(
                browseId: browseId,
                params: params,
                continuation: continuation,
                titleHint: titleHint,
                subtitleHint: subtitleHint,
                artworkHint: artworkHint
            )
            network.reportNetworkSuccess(duration: Date().timeIntervalSince(started))
            if continuation == nil && !detail.tracks.isEmpty {
                offline.updateSnapshotCollection(id: browseId, tracks: detail.tracks)
            }
            return detail
        } catch {
            network.reportNetworkFailure()
            let cached = offline.cachedCollectionTracks(for: browseId)
            if continuation == nil && !cached.isEmpty {
                return CollectionDetail(
                    id: browseId,
                    title: titleHint,
                    subtitle: subtitleHint,
                    artwork: artworkHint,
                    tracks: cached
                )
            }
            throw error
        }
    }

    public func loadLibraryPlaylists() async {
        guard signedIn else {
            libraryPlaylists = []
            return
        }
        if isOffline {
            libraryPlaylists = offline.snapshot.playlists
            return
        }

        isLoadingLibrary = true
        defer { isLoadingLibrary = false }

        do {
            let playlists = try await client.fetchLibraryPlaylists()
            libraryPlaylists = playlists
            offline.updateSnapshotPlaylists(playlists)
        } catch {
            if libraryPlaylists.isEmpty {
                libraryPlaylists = offline.snapshot.playlists
            }
        }
    }

    // MARK: - Playback Actions

    public func play(track: Track, in tracks: [Track]? = nil) {
        if let tracks, !tracks.isEmpty {
            queue = tracks
            if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                currentIndex = 0
            }
        } else if let existingIdx = queue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = existingIdx
        } else {
            queue = [track]
            currentIndex = 0
        }
        startPlayback(at: currentIndex)
    }

    public func playQueue(_ tracks: [Track], startAt index: Int = 0) {
        guard !tracks.isEmpty else { return }
        queue = tracks
        let clamped = max(0, min(index, tracks.count - 1))
        currentIndex = clamped
        startPlayback(at: clamped)
    }

    public func togglePlayPause() {
        if currentTrack == nil, !queue.isEmpty {
            let idx = max(0, min(currentIndex, queue.count - 1))
            startPlayback(at: idx)
            return
        }
        audio.togglePlayPause()
    }

    public func seek(to time: TimeInterval) {
        audio.seek(to: time)
        syncDiscordRPC(position: time)
    }

    private func prefetchBestPart(for track: Track?) {
        bestPartTask?.cancel()
        bestPartSeconds = nil
        isLoadingBestPart = false
        guard let track, !isOffline else { return }
        let trackId = track.id
        bestPartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let fetched = await self.client.fetchBestPartSeconds(videoId: trackId)
            guard !Task.isCancelled, self.currentTrack?.id == trackId else { return }
            self.bestPartSeconds = fetched
        }
    }

    public func jumpToBestPart() async {
        guard let track = currentTrack else { return }
        let trackId = track.id
        var target = bestPartSeconds
        if target == nil && !isOffline {
            isLoadingBestPart = true
            let fetched = await client.fetchBestPartSeconds(videoId: trackId)
            isLoadingBestPart = false
            guard currentTrack?.id == trackId else { return }
            if let fetched {
                bestPartSeconds = fetched
                target = fetched
            }
        }
        let effectiveDur = duration > 0 ? duration : (track.durationSeconds ?? 180)
        let resolved = target ?? TrackHighlightsService.fallbackBestPartSeconds(duration: effectiveDur)
        let clamped = max(0, effectiveDur > 1 ? min(resolved, effectiveDur - 1) : resolved)
        seek(to: clamped)
        if !isPlaying {
            audio.play()
        }
        showToast("\(t("player.best_part_jumped")) \(Formatters.duration(clamped))")
    }

    private func syncDiscordRPC(
        track: Track? = nil,
        useOverrideTrack: Bool = false,
        position: TimeInterval? = nil,
        isPlaying: Bool? = nil
    ) {
        let activeTrack = useOverrideTrack ? track : currentTrack
        let activePos = position ?? self.position
        let activePlaying = isPlaying ?? self.isPlaying
        let activeDur = duration > 0 ? duration : (activeTrack?.durationSeconds ?? 0)
        discordRPC.update(
            track: activeTrack,
            position: activePos,
            duration: activeDur,
            isPlaying: activePlaying,
            rate: effects.playbackSpeed
        )
    }

    public func toggleShuffle() {
        shuffle.toggle()
        showToast(shuffle ? "已开启随机播放" : "已关闭随机播放")
    }

    public func cycleRepeatMode() {
        repeatMode = repeatMode.next
        showToast(repeatMode.displayName)
    }

    public func nextTrack() {
        guard !queue.isEmpty else { return }
        if isOffline {
            if let nextOfflineIdx = findNextOfflinePlayableIndex(startingAfter: currentIndex, forward: true) {
                currentIndex = nextOfflineIdx
                startPlayback(at: nextOfflineIdx)
            } else {
                audio.pause()
                showToast("离线模式：队列中没有其他已下载歌曲")
            }
            return
        }

        if shuffle && queue.count > 1 {
            var candidates = Array(queue.indices)
            candidates.removeAll { $0 == currentIndex }
            if let picked = candidates.randomElement() {
                currentIndex = picked
                startPlayback(at: picked)
                return
            }
        }

        let nextIdx = currentIndex + 1
        if nextIdx < queue.count {
            currentIndex = nextIdx
            startPlayback(at: nextIdx)
        } else if repeatMode == .all {
            currentIndex = 0
            startPlayback(at: 0)
        } else {
            // Try radio autoplay when reaching end of queue online
            if let seed = currentTrack {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let radioTracks = try? await self.client.fetchRadio(videoId: seed.id), !radioTracks.isEmpty {
                        let existingIds = Set(self.queue.map(\.id))
                        let fresh = radioTracks.filter { !existingIds.contains($0.id) }
                        if !fresh.isEmpty {
                            self.queue.append(contentsOf: fresh)
                            self.currentIndex += 1
                            self.startPlayback(at: self.currentIndex)
                            return
                        }
                    }
                    self.audio.pause()
                }
            }
        }
    }

    public func previousTrack() {
        if position > 4.0 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        if isOffline {
            if let prevOfflineIdx = findNextOfflinePlayableIndex(startingAfter: currentIndex, forward: false) {
                currentIndex = prevOfflineIdx
                startPlayback(at: prevOfflineIdx)
            } else {
                seek(to: 0)
            }
            return
        }

        let prevIdx = currentIndex - 1
        if prevIdx >= 0 {
            currentIndex = prevIdx
            startPlayback(at: prevIdx)
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
            startPlayback(at: currentIndex)
        } else {
            seek(to: 0)
        }
    }

    public func playNext(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        let insertIndex = min(max(0, currentIndex + 1), queue.count)
        queue.insert(track, at: insertIndex)
        showToast("已添加到下一首播放")
    }

    public func appendToQueue(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        queue.append(track)
        showToast("已添加到播放队列")
    }

    public func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
        if queue.isEmpty {
            currentIndex = -1
            audio.stop()
        } else if index < currentIndex {
            currentIndex -= 1
        } else if index == currentIndex {
            let clamped = min(index, queue.count - 1)
            currentIndex = clamped
            startPlayback(at: clamped)
        }
    }

    public func clearQueue() {
        queue = []
        currentIndex = -1
        lyrics = nil
        audio.stop()
    }

    private func startPlayback(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let track = queue[index]
        let localAudio = offline.offlineAudioURL(for: track.id)

        if isOffline && localAudio == nil {
            // Bounded offline auto-skip across queue
            if let playableIdx = findNextOfflinePlayableIndex(startingAfter: index, forward: true) {
                currentIndex = playableIdx
                let playable = queue[playableIdx]
                beginPlayingResolvedTrack(playable, localAudio: offline.offlineAudioURL(for: playable.id))
            } else {
                audio.pause()
                showToast("离线模式：该歌曲尚未下载")
            }
            return
        }

        beginPlayingResolvedTrack(track, localAudio: localAudio)
    }

    private func beginPlayingResolvedTrack(_ track: Track, localAudio: URL?) {
        let localCover = offline.offlineCoverURL(for: track.id)
        recordedHistoryTrackId = ""
        offline.recordRecent(track)
        audio.loadAndPlay(
            track: track,
            localFileURL: localAudio,
            localCoverURL: localCover,
            isOffline: isOffline,
            lowBitrate: isWeakNetwork,
            client: client
        ) { [weak self] elapsed, success in
            guard let self else { return }
            if success {
                self.network.reportNetworkSuccess(duration: elapsed)
            } else {
                self.network.reportNetworkFailure()
            }
        }

        Task { @MainActor [weak self] in
            await self?.scrobble.updateNowPlaying(track: track)
        }
        triggerSmartDownloadsIfEligible()

        lyricsTask?.cancel()
        lyrics = offline.loadCachedLyrics(for: track.id)
        lyricsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.currentLyricSource = await self.lyricsManager.pinnedSource(for: track.id)
            self.currentTimingOverride = await self.lyricsManager.timingOverride(for: track.id)
            await self.refreshLyrics(for: track)
        }
    }

    private func handleTrackEnded() {
        if effects.consumeEndOfTrackSleepTimerIfNeeded() {
            audio.pause()
            showToast("本曲播放完毕，睡眠定时已暂停")
            return
        }
        if repeatMode == .one, queue.indices.contains(currentIndex) {
            seek(to: 0)
            audio.play()
            return
        }
        nextTrack()
    }

    private func handleStreamFailure(track: Track, message: String) {
        if isOffline {
            if let playableIdx = findNextOfflinePlayableIndex(startingAfter: currentIndex, forward: true),
               playableIdx != currentIndex {
                currentIndex = playableIdx
                startPlayback(at: playableIdx)
                return
            }
        }
        showToast(message)
    }

    /// Bounded O(N) scan for the next downloaded track in queue without infinite loops.
    private func findNextOfflinePlayableIndex(startingAfter index: Int, forward: Bool) -> Int? {
        guard !queue.isEmpty else { return nil }
        let count = queue.count
        for step in 1...count {
            let candidate = forward
                ? (index + step) % count
                : (index - step + count * 2) % count
            if candidate == index && count > 1 { continue }
            if offline.offlineAudioURL(for: queue[candidate].id) != nil {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Lyrics

    public func refreshLyrics(for track: Track, forceRefresh: Bool = false) async {
        let cached = forceRefresh ? nil : offline.loadCachedLyrics(for: track.id)
        if let cached, !cached.lines.isEmpty {
            if currentTrack?.id == track.id {
                lyrics = cached
            }
            return
        }
        guard !isOffline else {
            if currentTrack?.id == track.id {
                lyrics = nil
            }
            return
        }

        isLoadingLyrics = true
        defer { isLoadingLyrics = false }

        if let fetched = await lyricsManager.fetchLyrics(
            for: track,
            cached: cached,
            ytmClient: client,
            targetLanguage: language,
            forceRefresh: forceRefresh
        ) {
            offline.saveCachedLyrics(fetched)
            if currentTrack?.id == track.id {
                lyrics = fetched
            }
        } else if currentTrack?.id == track.id {
            lyrics = nil
        }
    }

    public func selectLyricSource(_ source: LyricSource, for track: Track) async {
        currentLyricSource = source
        await lyricsManager.setPinnedSource(source, for: track.id)
        offline.deleteCachedLyrics(trackId: track.id)
        await refreshLyrics(for: track, forceRefresh: true)
        showToast("歌词源已切换为：\(source.displayName)")
    }

    public func updateTimingOverride(_ override: LyricTimingOverride, for trackId: String) {
        currentTimingOverride = override
        Task {
            await lyricsManager.setTimingOverride(override, for: trackId)
        }
    }

    public func deleteCachedLyrics(trackId: String) {
        offline.deleteCachedLyrics(trackId: trackId)
        Task { await lyricsManager.invalidateMemoryCache(for: trackId) }
        if currentTrack?.id == trackId {
            lyrics = nil
        }
        showToast("已删除该歌曲歌词缓存")
    }

    public func clearAllCachedLyrics() {
        offline.clearAllCachedLyrics()
        Task { await lyricsManager.invalidateMemoryCache(for: nil) }
        lyrics = nil
        showToast("已清空全部歌词缓存")
    }

    // MARK: - Favorites & Offline Actions

    public func toggleFavorite(_ track: Track) {
        let added = offline.toggleFavorite(track)
        showToast(added ? "已添加到我喜欢" : "已取消喜欢")
    }

    public func isFavorite(_ trackId: String) -> Bool {
        offline.isFavorite(trackId)
    }

    public func downloadTrack(_ track: Track) {
        if offline.isDownloaded(track.id) {
            showToast("该歌曲已离线缓存")
            return
        }
        if isOffline {
            showToast("当前处于离线状态，无法下载")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.offline.downloadTrack(
                    track,
                    client: self.client,
                    lyricsManager: self.lyricsManager,
                    lowBitrate: self.isWeakNetwork
                )
                self.showToast("已离线下载：\(track.title)")
            } catch {
                self.showToast("下载失败：\(error.localizedDescription)")
            }
        }
    }

    public func downloadPlaylist(title: String, tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if isOffline {
            showToast("当前处于离线状态，无法批量下载")
            return
        }
        offline.downloadPlaylist(
            title: title,
            tracks: tracks,
            client: client,
            lyricsManager: lyricsManager,
            lowBitrate: isWeakNetwork
        )
        showToast("开始下载「\(title)」(\(tracks.count) 首)")
    }

    public func cancelBatchDownload() {
        offline.cancelBatchDownload()
        showToast("已取消批量下载")
    }

    public func deleteDownload(trackId: String) {
        offline.deleteDownload(trackId: trackId)
        showToast("已删除离线缓存")
    }

    public func clearAllDownloads() {
        offline.clearAllDownloads()
        showToast("已清空全部离线缓存")
    }

    public func downloadedTracks() -> [Track] {
        offline.downloadedTracks()
    }

    public func totalOfflineBytes() -> Int64 {
        offline.totalOfflineBytes()
    }

    // MARK: - Account & Settings

    public func setManualOfflineMode(_ enabled: Bool) {
        manualOfflineMode = enabled
        showToast(enabled ? "已开启手动离线模式" : "已恢复联网模式")
    }

    public func setTheme(_ newTheme: ThemeStyle) {
        theme = newTheme
    }

    public func signIn(cookie: String, authUser: String = "0", asGuestUntilMidnight: Bool = false) async {
        await client.setCookie(cookie, authUser: authUser)
        signedIn = await client.isSignedIn
        if signedIn {
            if asGuestUntilMidnight {
                let nextMidnight = Calendar.current.nextDate(
                    after: Date(),
                    matching: DateComponents(hour: 0, minute: 0, second: 0),
                    matchingPolicy: .nextTime
                ) ?? Date().addingTimeInterval(12 * 3600)
                isGuestSession = true
                guestExpiresAt = nextMidnight
                UserDefaults.standard.set(nextMidnight.timeIntervalSince1970, forKey: Self.guestExpiresAtDefaultsKey)
                scheduleGuestMidnightTimer(until: nextMidnight)
            } else {
                clearGuestExpiryState()
            }
            await refreshAccountAndLibrary()
            await loadHome(force: true)
            showToast(asGuestUntilMidnight ? "访客账号已登录（将于今日零点自动退出）" : "账号已登录")
        }
    }

    public func signOut() async {
        await LoginWebView.clearWebCookies()
        await client.clearCookie()
        clearGuestExpiryState()
        signedIn = false
        accountProfile = AccountProfile()
        libraryPlaylists = []
        offline.clearAccountData()
        showToast("已退出账号（离线缓存与收藏已保留）")
        if !isOffline {
            await loadHome(force: true)
        }
    }

    private func clearGuestExpiryState() {
        guestExpiryTask?.cancel()
        guestExpiryTask = nil
        isGuestSession = false
        guestExpiresAt = nil
        UserDefaults.standard.removeObject(forKey: Self.guestExpiresAtDefaultsKey)
    }

    public func enforceGuestMidnightExpiryIfNeeded() async {
        guard isGuestSession, let expiry = guestExpiresAt else { return }
        if Date() >= expiry {
            await LoginWebView.clearWebCookies()
            await signOut()
            showToast("访客登录已到零点，已自动退出账号")
        } else {
            scheduleGuestMidnightTimer(until: expiry)
        }
    }

    private func scheduleGuestMidnightTimer(until expiry: Date) {
        guestExpiryTask?.cancel()
        let delay = max(1.0, expiry.timeIntervalSinceNow)
        guestExpiryTask = Task { @MainActor [weak self] in
            let ns = UInt64(min(delay, 86_400) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard let self, !Task.isCancelled else { return }
            await self.enforceGuestMidnightExpiryIfNeeded()
        }
    }

    // MARK: - Proxy, Local Playlists & Backup/Restore

    public func applyProxyConfig(_ config: ProxyConfig) {
        proxyConfig = config
        Task {
            await client.setProxyConfig(config)
        }
        showToast(config.isValid ? "已启用代理 \(config.host):\(config.port)" : "已关闭网络代理")
    }

    public func createLocalPlaylist(title: String, subtitle: String = "", tracks: [Track] = []) {
        offline.createLocalPlaylist(title: title, subtitle: subtitle, tracks: tracks)
        showToast("已保存本地歌单「\(title)」")
    }

    public func deleteLocalPlaylist(id: String) {
        offline.deleteLocalPlaylist(id: id)
        showToast("已删除本地歌单")
    }

    public func makeBackupPayload() -> AppBackupPayload {
        AppBackupPayload(
            version: 1,
            exportedAt: Date(),
            localPlaylists: offline.localPlaylists,
            favorites: offline.favorites,
            recents: offline.recents,
            listeningHistory: offline.listeningHistory,
            eqState: effects.eqState,
            settings: AppBackupSettings(
                theme: theme,
                language: language,
                showTranslation: showTranslation,
                showRomaji: showRomaji,
                playbackSpeed: effects.playbackSpeed,
                loudnessNormalization: effects.loudnessNormalization,
                musicHapticsEnabled: effects.musicHapticsEnabled,
                smartDownloadsEnabled: offline.smartDownloadsEnabled,
                smartDownloadsCap: offline.smartDownloadsCap,
                proxy: proxyConfig,
                alarm: effects.alarmConfig
            )
        )
    }

    public func restoreBackup(from data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(AppBackupPayload.self, from: data)
        offline.restoreBackupData(
            localPlaylists: payload.localPlaylists,
            favorites: payload.favorites,
            recents: payload.recents,
            listeningHistory: payload.listeningHistory
        )
        effects.eqState = payload.eqState
        theme = payload.settings.theme
        language = payload.settings.language
        showTranslation = payload.settings.showTranslation
        showRomaji = payload.settings.showRomaji
        effects.playbackSpeed = payload.settings.playbackSpeed
        effects.loudnessNormalization = payload.settings.loudnessNormalization
        effects.musicHapticsEnabled = payload.settings.musicHapticsEnabled
        offline.smartDownloadsEnabled = payload.settings.smartDownloadsEnabled
        offline.smartDownloadsCap = payload.settings.smartDownloadsCap
        applyProxyConfig(payload.settings.proxy)
        Task {
            await effects.applyAlarmSchedule(payload.settings.alarm)
        }
        showToast("已恢复备份（歌单 \(payload.localPlaylists.count) · 收藏 \(payload.favorites.count)）")
    }

    private func refreshAccountAndLibrary() async {
        async let profileTask = try? client.fetchAccountProfile()
        await loadLibraryPlaylists()
        if let profile = await profileTask {
            accountProfile = profile
        }
    }

    // MARK: - Toast

    public func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }
}
