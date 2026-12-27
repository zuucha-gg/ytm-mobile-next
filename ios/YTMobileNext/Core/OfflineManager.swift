import Combine
import Foundation

@MainActor
public final class OfflineManager: ObservableObject {
    @Published public private(set) var downloadedIds: Set<String> = []
    @Published public private(set) var favorites: [Track] = []
    @Published public private(set) var recents: [Track] = []
    @Published public private(set) var localPlaylists: [LocalPlaylist] = []
    @Published public private(set) var listeningHistory: [ListeningRecord] = []
    @Published public private(set) var snapshot: OfflineLibrarySnapshot = OfflineLibrarySnapshot()
    @Published public private(set) var batchProgress: BatchDownloadProgress = BatchDownloadProgress()
    @Published public private(set) var activeDownloadIds: Set<String> = []
    @Published public var smartDownloadsEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(smartDownloadsEnabled, forKey: Self.smartEnabledKey)
        }
    }
    @Published public var smartDownloadsCap: Int = 100 {
        didSet {
            UserDefaults.standard.set(smartDownloadsCap, forKey: Self.smartCapKey)
        }
    }
    @Published public private(set) var smartCachedIds: [String] = []

    private static let smartEnabledKey = "ytm_mobile_next_smart_dl_enabled"
    private static let smartCapKey = "ytm_mobile_next_smart_dl_cap"

    private let fileManager = FileManager.default
    private let baseDirectory: URL
    private let audioDirectory: URL
    private let coverDirectory: URL
    private let lyricsDirectory: URL
    private let snapshotURL: URL
    private let favoritesURL: URL
    private let recentsURL: URL
    private let localPlaylistsURL: URL
    private let listeningHistoryURL: URL
    private let smartIdsURL: URL

    private var batchTask: Task<Void, Never>?
    private var smartDownloadTask: Task<Void, Never>?

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.baseDirectory = docs
        self.audioDirectory = docs.appendingPathComponent("offline", isDirectory: true)
        self.coverDirectory = docs.appendingPathComponent("offline_covers", isDirectory: true)
        self.lyricsDirectory = docs.appendingPathComponent("offline_lyrics", isDirectory: true)
        self.snapshotURL = docs.appendingPathComponent("offline_library_snapshot.json")
        self.favoritesURL = docs.appendingPathComponent("favorites.json")
        self.recentsURL = docs.appendingPathComponent("recents.json")
        self.localPlaylistsURL = docs.appendingPathComponent("local_playlists.json")
        self.listeningHistoryURL = docs.appendingPathComponent("listening_history.json")
        self.smartIdsURL = docs.appendingPathComponent("smart_cached_ids.json")

        self.smartDownloadsEnabled = UserDefaults.standard.bool(forKey: Self.smartEnabledKey)
        let savedCap = UserDefaults.standard.integer(forKey: Self.smartCapKey)
        if [50, 100, 200, 500].contains(savedCap) {
            self.smartDownloadsCap = savedCap
        }

        ensureDirectories()
        loadInitialState()
    }

    private func ensureDirectories() {
        for dir in [audioDirectory, coverDirectory, lyricsDirectory] {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private func loadInitialState() {
        if let loaded: OfflineLibrarySnapshot = decodeJSON(from: snapshotURL) {
            self.snapshot = loaded
        }
        if let loadedFavs: [Track] = decodeJSON(from: favoritesURL) {
            self.favorites = loadedFavs
        }
        if let loadedRecents: [Track] = decodeJSON(from: recentsURL) {
            self.recents = loadedRecents
        }
        if let loadedPlaylists: [LocalPlaylist] = decodeJSON(from: localPlaylistsURL) {
            self.localPlaylists = loadedPlaylists
        }
        if let loadedHistory: [ListeningRecord] = decodeJSON(from: listeningHistoryURL) {
            self.listeningHistory = loadedHistory
        }
        if let loadedSmart: [String] = decodeJSON(from: smartIdsURL) {
            self.smartCachedIds = loadedSmart
        }
        refreshDownloadedIds()
    }

    public func refreshDownloadedIds() {
        guard let entries = try? fileManager.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            downloadedIds = []
            return
        }
        var ids = Set<String>()
        for url in entries where url.pathExtension.lowercased() == "m4a" {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 1024 {
                ids.insert(url.deletingPathExtension().lastPathComponent)
            }
        }
        downloadedIds = ids
    }

    // MARK: - File Paths & Queries

    public func offlineAudioURL(for trackId: String) -> URL? {
        let url = audioDirectory.appendingPathComponent("\(sanitizedId(trackId)).m4a")
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 1024 {
            return url
        }
        return nil
    }

    public func offlineCoverURL(for trackId: String) -> URL? {
        let url = coverDirectory.appendingPathComponent("\(sanitizedId(trackId)).jpg")
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    public func isDownloaded(_ trackId: String) -> Bool {
        downloadedIds.contains(sanitizedId(trackId))
    }

    public func downloadedTracks() -> [Track] {
        let ids = downloadedIds
        return ids.compactMap { id in
            snapshot.downloadedTracks[id] ?? favorites.first(where: { $0.id == id }) ?? recents.first(where: { $0.id == id })
        }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func totalOfflineBytes() -> Int64 {
        var total: Int64 = 0
        for dir in [audioDirectory, coverDirectory, lyricsDirectory] {
            guard let items = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
                continue
            }
            for item in items {
                if let size = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    // MARK: - Single & Batch Download

    public func downloadTrack(
        _ track: Track,
        client: YTMClient,
        lyricsManager: LyricsManager? = nil,
        lowBitrate: Bool = false
    ) async throws {
        let safeId = sanitizedId(track.id)
        if offlineAudioURL(for: safeId) != nil {
            snapshot.downloadedTracks[safeId] = track
            persistSnapshot()
            downloadedIds.insert(safeId)
            return
        }

        activeDownloadIds.insert(safeId)
        defer { activeDownloadIds.remove(safeId) }

        let stream = try await client.resolveAudioStream(videoId: track.id, lowBitrate: lowBitrate)
        if stream.isHLS {
            throw YTMClientError.streamUnavailable("直播或 HLS 音频暂不支持离线下载")
        }

        var request = URLRequest(url: stream.url)
        for (k, v) in stream.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            try? fileManager.removeItem(at: tempURL)
            throw YTMClientError.streamUnavailable("离线下载失败")
        }

        let targetAudio = audioDirectory.appendingPathComponent("\(safeId).m4a")
        if fileManager.fileExists(atPath: targetAudio.path) {
            try? fileManager.removeItem(at: targetAudio)
        }
        try fileManager.moveItem(at: tempURL, to: targetAudio)

        // Download cover art best-effort
        if let artURL = track.fallbackArtworkURL {
            Task.detached(priority: .utility) { [coverDirectory] in
                if let (data, resp) = try? await URLSession.shared.data(from: artURL),
                   let httpResp = resp as? HTTPURLResponse,
                   (200...299).contains(httpResp.statusCode),
                   !data.isEmpty {
                    let coverFile = coverDirectory.appendingPathComponent("\(safeId).jpg")
                    try? data.write(to: coverFile, options: .atomic)
                }
            }
        }

        // Cache lyrics best-effort
        if let lyricsManager {
            if let lyrics = await lyricsManager.fetchLyrics(for: track, cached: nil) {
                saveCachedLyrics(lyrics)
            }
        }

        snapshot.downloadedTracks[safeId] = track
        snapshot.updatedAt = Date()
        persistSnapshot()
        downloadedIds.insert(safeId)
    }

    public func downloadPlaylist(
        title: String,
        tracks: [Track],
        client: YTMClient,
        lyricsManager: LyricsManager? = nil,
        lowBitrate: Bool = false
    ) {
        batchTask?.cancel()
        let uniqueTracks: [Track] = {
            var seen = Set<String>()
            return tracks.filter { seen.insert($0.id).inserted }
        }()
        guard !uniqueTracks.isEmpty else { return }

        batchProgress = BatchDownloadProgress(
            active: true,
            title: title,
            done: 0,
            total: uniqueTracks.count,
            failed: 0
        )

        batchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var done = 0
            var failed = 0
            for track in uniqueTracks {
                if Task.isCancelled { break }
                do {
                    try await self.downloadTrack(
                        track,
                        client: client,
                        lyricsManager: lyricsManager,
                        lowBitrate: lowBitrate
                    )
                } catch {
                    if Task.isCancelled { break }
                    failed += 1
                }
                done += 1
                self.batchProgress = BatchDownloadProgress(
                    active: true,
                    title: title,
                    done: done,
                    total: uniqueTracks.count,
                    failed: failed
                )
            }
            self.batchProgress = BatchDownloadProgress(
                active: false,
                title: title,
                done: done,
                total: uniqueTracks.count,
                failed: failed
            )
            self.batchTask = nil
        }
    }

    public func cancelBatchDownload() {
        batchTask?.cancel()
        batchTask = nil
        if batchProgress.active {
            batchProgress = BatchDownloadProgress(
                active: false,
                title: batchProgress.title,
                done: batchProgress.done,
                total: batchProgress.total,
                failed: batchProgress.failed
            )
        }
    }

    public func deleteDownload(trackId: String) {
        let safeId = sanitizedId(trackId)
        try? fileManager.removeItem(at: audioDirectory.appendingPathComponent("\(safeId).m4a"))
        try? fileManager.removeItem(at: coverDirectory.appendingPathComponent("\(safeId).jpg"))
        try? fileManager.removeItem(at: lyricsDirectory.appendingPathComponent("\(safeId).json"))
        snapshot.downloadedTracks.removeValue(forKey: safeId)
        snapshot.updatedAt = Date()
        persistSnapshot()
        downloadedIds.remove(safeId)
    }

    public func clearAllDownloads() {
        cancelBatchDownload()
        for dir in [audioDirectory, coverDirectory, lyricsDirectory] {
            if let items = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for item in items {
                    try? fileManager.removeItem(at: item)
                }
            }
        }
        snapshot.downloadedTracks.removeAll()
        snapshot.updatedAt = Date()
        persistSnapshot()
        downloadedIds.removeAll()
    }

    // MARK: - Lyrics Disk Cache

    public func saveCachedLyrics(_ lyrics: LyricsData) {
        let file = lyricsDirectory.appendingPathComponent("\(sanitizedId(lyrics.trackId)).json")
        encodeJSON(lyrics, to: file)
    }

    public func loadCachedLyrics(for trackId: String) -> LyricsData? {
        let file = lyricsDirectory.appendingPathComponent("\(sanitizedId(trackId)).json")
        return decodeJSON(from: file)
    }

    public func listCachedLyrics() -> [CachedLyricsEntry] {
        guard let items = try? fileManager.contentsOfDirectory(
            at: lyricsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else {
            return []
        }
        var entries: [CachedLyricsEntry] = []
        for url in items where url.pathExtension.lowercased() == "json" {
            guard let lyrics: LyricsData = decodeJSON(from: url) else { continue }
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            let updatedAt = vals?.contentModificationDate ?? Date()
            let knownTrack = snapshot.downloadedTracks[lyrics.trackId]
                ?? favorites.first(where: { $0.id == lyrics.trackId })
                ?? recents.first(where: { $0.id == lyrics.trackId })
            entries.append(
                CachedLyricsEntry(
                    trackId: lyrics.trackId,
                    title: knownTrack?.title ?? lyrics.trackId,
                    artist: knownTrack?.displayArtist ?? "",
                    source: lyrics.source,
                    lineCount: lyrics.lines.count,
                    byteSize: size,
                    updatedAt: updatedAt
                )
            )
        }
        return entries.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func totalLyricsCacheBytes() -> Int64 {
        guard let items = try? fileManager.contentsOfDirectory(at: lyricsDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for item in items {
            if let size = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public func deleteCachedLyrics(trackId: String) {
        let file = lyricsDirectory.appendingPathComponent("\(sanitizedId(trackId)).json")
        try? fileManager.removeItem(at: file)
    }

    public func clearAllCachedLyrics() {
        if let items = try? fileManager.contentsOfDirectory(at: lyricsDirectory, includingPropertiesForKeys: nil) {
            for item in items {
                try? fileManager.removeItem(at: item)
            }
        }
    }

    // MARK: - Local Playlists & Listening History

    @discardableResult
    public func createLocalPlaylist(title: String, subtitle: String = "", tracks: [Track] = []) -> LocalPlaylist {
        let playlist = LocalPlaylist(title: title, subtitle: subtitle, tracks: tracks)
        localPlaylists.insert(playlist, at: 0)
        encodeJSON(localPlaylists, to: localPlaylistsURL)
        return playlist
    }

    public func deleteLocalPlaylist(id: String) {
        localPlaylists.removeAll { $0.id == id }
        encodeJSON(localPlaylists, to: localPlaylistsURL)
    }

    public func addTrack(_ track: Track, toLocalPlaylist id: String) {
        guard let idx = localPlaylists.firstIndex(where: { $0.id == id }) else { return }
        if !localPlaylists[idx].tracks.contains(where: { $0.id == track.id }) {
            localPlaylists[idx].tracks.append(track)
            localPlaylists[idx].updatedAt = Date()
            encodeJSON(localPlaylists, to: localPlaylistsURL)
        }
    }

    public func recordListeningHistory(track: Track, listenedDuration: Double) {
        let record = ListeningRecord(
            trackId: track.id,
            title: track.title,
            artist: track.displayArtist,
            artwork: track.artwork,
            playedAt: Date(),
            durationSeconds: max(30, listenedDuration)
        )
        listeningHistory.insert(record, at: 0)
        if listeningHistory.count > 1000 {
            listeningHistory = Array(listeningHistory.prefix(1000))
        }
        encodeJSON(listeningHistory, to: listeningHistoryURL)
    }

    public func restoreBackupData(
        localPlaylists: [LocalPlaylist],
        favorites: [Track],
        recents: [Track],
        listeningHistory: [ListeningRecord]
    ) {
        self.localPlaylists = localPlaylists
        self.favorites = favorites
        self.recents = recents
        self.listeningHistory = listeningHistory
        encodeJSON(localPlaylists, to: localPlaylistsURL)
        encodeJSON(favorites, to: favoritesURL)
        encodeJSON(recents, to: recentsURL)
        encodeJSON(listeningHistory, to: listeningHistoryURL)
    }

    // MARK: - Smart Downloads (Wi-Fi Only Auto-Caching & Eviction)

    public func runSmartDownloadsIfEligible(
        isWiFiAvailable: Bool,
        client: YTMClient,
        lyricsManager: LyricsManager
    ) {
        guard smartDownloadsEnabled, isWiFiAvailable else { return }
        guard smartDownloadTask == nil else { return }

        let cap = max(50, smartDownloadsCap)
        // Candidate pool: favorites first, then recent plays
        var seen = Set<String>()
        let candidates = (favorites + recents).filter { seen.insert($0.id).inserted }
        let missing = candidates.filter { !isDownloaded($0.id) }.prefix(8)
        guard !missing.isEmpty else {
            evictSmartDownloadsIfOverCap(cap: cap)
            return
        }

        smartDownloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.smartDownloadTask = nil }
            for track in missing {
                if Task.isCancelled || !self.smartDownloadsEnabled { break }
                do {
                    try await self.downloadTrack(
                        track,
                        client: client,
                        lyricsManager: lyricsManager,
                        lowBitrate: false
                    )
                    let safeId = self.sanitizedId(track.id)
                    self.smartCachedIds.removeAll { $0 == safeId }
                    self.smartCachedIds.append(safeId)
                    self.encodeJSON(self.smartCachedIds, to: self.smartIdsURL)
                    self.evictSmartDownloadsIfOverCap(cap: cap)
                } catch {
                    // Best-effort background smart caching
                }
            }
        }
    }

    private func evictSmartDownloadsIfOverCap(cap: Int) {
        while smartCachedIds.count > cap {
            let oldestId = smartCachedIds.removeFirst()
            deleteDownload(trackId: oldestId)
        }
        encodeJSON(smartCachedIds, to: smartIdsURL)
    }

    // MARK: - Favorites & Recents

    @discardableResult
    public func toggleFavorite(_ track: Track) -> Bool {
        if let idx = favorites.firstIndex(where: { $0.id == track.id }) {
            favorites.remove(at: idx)
            encodeJSON(favorites, to: favoritesURL)
            return false
        } else {
            favorites.insert(track, at: 0)
            encodeJSON(favorites, to: favoritesURL)
            return true
        }
    }

    public func isFavorite(_ trackId: String) -> Bool {
        favorites.contains(where: { $0.id == trackId })
    }

    public func recordRecent(_ track: Track) {
        recents.removeAll { $0.id == track.id }
        recents.insert(track, at: 0)
        if recents.count > 100 {
            recents = Array(recents.prefix(100))
        }
        encodeJSON(recents, to: recentsURL)
    }

    // MARK: - Library Snapshot & Account Sign-Out

    public func updateSnapshotPlaylists(_ playlists: [PlaylistSummary]) {
        snapshot.playlists = playlists
        snapshot.updatedAt = Date()
        persistSnapshot()
    }

    public func updateSnapshotCollection(id: String, tracks: [Track]) {
        snapshot.collectionTracks[id] = tracks
        snapshot.updatedAt = Date()
        persistSnapshot()
    }

    public func cachedCollectionTracks(for id: String) -> [Track] {
        snapshot.collectionTracks[id] ?? []
    }

    /// Clears account playlists in snapshot while preserving offline downloads, favorites, and recents.
    public func clearAccountData() {
        snapshot.playlists = []
        snapshot.collectionTracks = [:]
        snapshot.updatedAt = Date()
        persistSnapshot()
    }

    // MARK: - Helpers

    private func persistSnapshot() {
        encodeJSON(snapshot, to: snapshotURL)
    }

    private func sanitizedId(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.filter { allowed.contains($0) }
        return cleaned.isEmpty ? "unknown" : String(String.UnicodeScalarView(cleaned))
    }

    private func encodeJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func decodeJSON<T: Decodable>(from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }
}
