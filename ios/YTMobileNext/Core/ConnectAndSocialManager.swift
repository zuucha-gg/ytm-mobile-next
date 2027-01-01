import Combine
import CryptoKit
import Foundation

// MARK: - LAN PC Remote Connect (ytm-desk-next)

public struct ConnectRemoteState: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String
    public var isPlaying: Bool
    public var position: Double
    public var duration: Double
    public var volume: Double

    public init(
        title: String = "",
        artist: String = "",
        isPlaying: Bool = false,
        position: Double = 0,
        duration: Double = 0,
        volume: Double = 0.8
    ) {
        self.title = title
        self.artist = artist
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.volume = volume
    }
}

@MainActor
public final class ConnectClient: ObservableObject {
    private static let hostKey = "ytm_mobile_next_connect_host"
    private static let portKey = "ytm_mobile_next_connect_port"
    private static let tokenKey = "ytm_mobile_next_connect_token"

    @Published public var host: String = "" {
        didSet { UserDefaults.standard.set(host, forKey: Self.hostKey) }
    }
    @Published public var port: Int = 9863 {
        didSet { UserDefaults.standard.set(port, forKey: Self.portKey) }
    }
    @Published public var token: String = "" {
        didSet { UserDefaults.standard.set(token, forKey: Self.tokenKey) }
    }
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var statusMessage: String = "未连接"
    @Published public private(set) var discoveredHosts: [String] = []
    @Published public private(set) var remoteState: ConnectRemoteState = ConnectRemoteState()

    private var pollTask: Task<Void, Never>?
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        self.session = URLSession(configuration: config)

        self.host = UserDefaults.standard.string(forKey: Self.hostKey) ?? ""
        let savedPort = UserDefaults.standard.integer(forKey: Self.portKey)
        if savedPort > 0 && savedPort <= 65535 {
            self.port = savedPort
        }
        self.token = UserDefaults.standard.string(forKey: Self.tokenKey) ?? ""
    }

    private var baseURL: URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let scheme = trimmed.hasPrefix("http") ? "" : "http://"
        return URL(string: "\(scheme)\(trimmed):\(port)")
    }

    public func connect() async {
        guard let base = baseURL else {
            statusMessage = "请输入 PC 局域网 IP"
            isConnected = false
            return
        }
        statusMessage = "正在连接 \(base.absoluteString)..."
        let ok = await pollOnce()
        if ok {
            isConnected = true
            statusMessage = "已连接 \(host):\(port)"
            startPolling()
        } else {
            isConnected = false
            statusMessage = "连接失败，请确认 ytm-desk-next 远程控制已开启"
        }
    }

    public func disconnect() {
        pollTask?.cancel()
        pollTask = nil
        isConnected = false
        statusMessage = "已断开连接"
    }

    public func scanLocalSubnet(prefix: String = "192.168.1.") async {
        guard !isScanning else { return }
        isScanning = true
        discoveredHosts = []
        defer { isScanning = false }

        let targetPort = port
        let sessionRef = session
        var found: [String] = []

        await withTaskGroup(of: String?.self) { group in
            for lastOctet in 2...64 {
                let candidate = "\(prefix)\(lastOctet)"
                group.addTask {
                    guard let url = URL(string: "http://\(candidate):\(targetPort)/api/state") else { return nil }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 0.8
                    if let (_, resp) = try? await sessionRef.data(for: req),
                       let http = resp as? HTTPURLResponse,
                       (200...299).contains(http.statusCode) {
                        return candidate
                    }
                    return nil
                }
            }
            for await hit in group {
                if let hit { found.append(hit) }
            }
        }
        discoveredHosts = found.sorted()
        if let first = discoveredHosts.first, host.isEmpty {
            host = first
        }
    }

    public func sendCommand(_ action: String, payload: [String: Any] = [:]) async -> Bool {
        guard let base = baseURL else { return false }
        let endpoints = ["/api/command", "/command"]
        for path in endpoints {
            guard let url = URL(string: base.absoluteString + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            var body = payload
            body["action"] = action
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                _ = await pollOnce()
                return true
            }
        }
        return false
    }

    public func sendTrackToPC(_ track: Track) async -> Bool {
        await sendCommand("playTrack", payload: [
            "videoId": track.id,
            "title": track.title,
            "artist": track.artist,
            "artwork": track.artwork
        ])
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.isConnected {
                let ok = await self.pollOnce()
                if !ok {
                    self.isConnected = false
                    self.statusMessage = "与 PC 的连接已断开"
                    break
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    @discardableResult
    private func pollOnce() async -> Bool {
        guard let base = baseURL else { return false }
        for path in ["/api/state", "/state"] {
            guard let url = URL(string: base.absoluteString + path) else { continue }
            var req = URLRequest(url: url)
            if !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let trackObj = json["track"] as? [String: Any]
                let title = (trackObj?["title"] as? String) ?? (json["title"] as? String) ?? ""
                let artist = (trackObj?["artist"] as? String) ?? (json["artist"] as? String) ?? ""
                let playing = (json["isPlaying"] as? Bool) ?? (json["playing"] as? Bool) ?? false
                let pos = (json["position"] as? Double) ?? 0
                let dur = (json["duration"] as? Double) ?? 0
                let vol = (json["volume"] as? Double) ?? 0.8
                remoteState = ConnectRemoteState(
                    title: title,
                    artist: artist,
                    isPlaying: playing,
                    position: pos,
                    duration: dur,
                    volume: vol
                )
                return true
            }
        }
        return false
    }
}

// MARK: - Listen Together Room Client

public struct ListenTogetherChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let sender: String
    public let text: String
    public let timestamp: TimeInterval
    public let isReaction: Bool
    public let reactionSymbol: String?

    public init(
        id: String = UUID().uuidString,
        sender: String,
        text: String,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        isReaction: Bool = false,
        reactionSymbol: String? = nil
    ) {
        self.id = id
        self.sender = sender
        self.text = text
        self.timestamp = timestamp
        self.isReaction = isReaction
        self.reactionSymbol = reactionSymbol
    }
}

public enum ListenTogetherReaction: String, CaseIterable, Identifiable, Sendable {
    case heart
    case flame
    case clap
    case sparkles
    case music
    case star

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .heart: return "heart.fill"
        case .flame: return "flame.fill"
        case .clap: return "hands.clap.fill"
        case .sparkles: return "sparkles"
        case .music: return "music.note"
        case .star: return "star.fill"
        }
    }

    public var label: String {
        switch self {
        case .heart: return "Love"
        case .flame: return "Fire"
        case .clap: return "Clap"
        case .sparkles: return "Vibe"
        case .music: return "Jam"
        case .star: return "Star"
        }
    }
}

public struct ListenTogetherReactionBurst: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let symbolName: String
    public let sender: String

    public init(id: UUID = UUID(), symbolName: String, sender: String) {
        self.id = id
        self.symbolName = symbolName
        self.sender = sender
    }
}

public struct ListenTogetherRoomState: Codable, Equatable, Sendable {
    public var roomCode: String
    public var hostName: String
    public var participants: [String]
    public var trackId: String
    public var trackTitle: String
    public var trackArtist: String
    public var trackArtwork: String
    public var isPlaying: Bool
    public var position: Double
    public var messages: [ListenTogetherChatMessage]

    public init(
        roomCode: String = "",
        hostName: String = "",
        participants: [String] = [],
        trackId: String = "",
        trackTitle: String = "",
        trackArtist: String = "",
        trackArtwork: String = "",
        isPlaying: Bool = false,
        position: Double = 0,
        messages: [ListenTogetherChatMessage] = []
    ) {
        self.roomCode = roomCode
        self.hostName = hostName
        self.participants = participants
        self.trackId = trackId
        self.trackTitle = trackTitle
        self.trackArtist = trackArtist
        self.trackArtwork = trackArtwork
        self.isPlaying = isPlaying
        self.position = position
        self.messages = messages
    }

    enum CodingKeys: String, CodingKey {
        case roomCode, hostName, participants, trackId, trackTitle, trackArtist, trackArtwork, isPlaying, position, messages
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.roomCode = try c.decodeIfPresent(String.self, forKey: .roomCode) ?? ""
        self.hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? ""
        self.participants = try c.decodeIfPresent([String].self, forKey: .participants) ?? []
        self.trackId = try c.decodeIfPresent(String.self, forKey: .trackId) ?? ""
        self.trackTitle = try c.decodeIfPresent(String.self, forKey: .trackTitle) ?? ""
        self.trackArtist = try c.decodeIfPresent(String.self, forKey: .trackArtist) ?? ""
        self.trackArtwork = try c.decodeIfPresent(String.self, forKey: .trackArtwork) ?? ""
        self.isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        self.position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        self.messages = try c.decodeIfPresent([ListenTogetherChatMessage].self, forKey: .messages) ?? []
    }
}

@MainActor
public final class ListenTogetherClient: ObservableObject {
    private static let serverKey = "ytm_mobile_next_lt_server"
    private static let nameKey = "ytm_mobile_next_lt_display_name"

    @Published public var serverURL: String = "" {
        didSet { UserDefaults.standard.set(serverURL, forKey: Self.serverKey) }
    }
    @Published public var displayName: String = "iOS Listener" {
        didSet { UserDefaults.standard.set(displayName, forKey: Self.nameKey) }
    }
    @Published public private(set) var isInRoom: Bool = false
    @Published public private(set) var isHost: Bool = false
    @Published public private(set) var roomState: ListenTogetherRoomState = ListenTogetherRoomState()
    @Published public private(set) var chatMessages: [ListenTogetherChatMessage] = []
    @Published public private(set) var activeReactionBursts: [ListenTogetherReactionBurst] = []
    @Published public private(set) var statusText: String = "未加入一起听房间"

    public var onRemoteSyncTrack: (@MainActor (Track, Double, Bool) -> Void)?

    private var syncTask: Task<Void, Never>?
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        self.session = URLSession(configuration: config)
        self.serverURL = UserDefaults.standard.string(forKey: Self.serverKey) ?? ""
        if let savedName = UserDefaults.standard.string(forKey: Self.nameKey), !savedName.isEmpty {
            self.displayName = savedName
        }
    }

    public func hostRoom(currentTrack: Track?, position: Double, isPlaying: Bool) async {
        let code = String(format: "%06d", Int.random(in: 100000...999999))
        roomState = ListenTogetherRoomState(
            roomCode: code,
            hostName: displayName,
            participants: [displayName],
            trackId: currentTrack?.id ?? "",
            trackTitle: currentTrack?.title ?? "",
            trackArtist: currentTrack?.artist ?? "",
            trackArtwork: currentTrack?.artwork ?? "",
            isPlaying: isPlaying,
            position: position
        )
        isHost = true
        isInRoom = true
        statusText = "正在主持房间 #\(code)"

        if let base = normalizedServerURL() {
            await pushHostState(to: base)
            startSyncLoop()
        }
    }

    public func joinRoom(code: String) async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusText = "请输入房间号"
            return
        }
        isHost = false
        isInRoom = true
        roomState.roomCode = trimmed
        statusText = "已加入房间 #\(trimmed)"
        if let base = normalizedServerURL() {
            await pullRoomState(from: base, code: trimmed)
            startSyncLoop()
        }
    }

    public func leaveRoom() {
        syncTask?.cancel()
        syncTask = nil
        isInRoom = false
        isHost = false
        roomState = ListenTogetherRoomState()
        chatMessages = []
        activeReactionBursts = []
        statusText = "已离开房间"
    }

    public func sendChatMessage(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isInRoom, !trimmed.isEmpty else { return }
        let sender = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "iOS Listener" : displayName
        let msg = ListenTogetherChatMessage(sender: sender, text: trimmed)
        appendMessage(msg)
        if let base = normalizedServerURL() {
            await postChatMessage(msg, to: base)
            if isHost {
                await pushHostState(to: base)
            }
        }
    }

    public func sendReaction(_ reaction: ListenTogetherReaction) async {
        guard isInRoom else { return }
        let sender = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "iOS Listener" : displayName
        let msg = ListenTogetherChatMessage(
            sender: sender,
            text: reaction.label,
            isReaction: true,
            reactionSymbol: reaction.symbolName
        )
        appendMessage(msg)
        triggerReactionBurst(symbolName: reaction.symbolName, sender: sender)
        if let base = normalizedServerURL() {
            await postChatMessage(msg, to: base)
            if isHost {
                await pushHostState(to: base)
            }
        }
    }

    private func appendMessage(_ msg: ListenTogetherChatMessage) {
        guard !chatMessages.contains(where: { $0.id == msg.id }) else { return }
        chatMessages.append(msg)
        if chatMessages.count > 80 {
            chatMessages = Array(chatMessages.suffix(80))
        }
        roomState.messages = chatMessages
    }

    private func triggerReactionBurst(symbolName: String, sender: String) {
        let burst = ListenTogetherReactionBurst(symbolName: symbolName, sender: sender)
        activeReactionBursts.append(burst)
        if activeReactionBursts.count > 8 {
            activeReactionBursts.removeFirst(activeReactionBursts.count - 8)
        }
        let burstId = burst.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            self?.activeReactionBursts.removeAll { $0.id == burstId }
        }
    }

    private func postChatMessage(_ msg: ListenTogetherChatMessage, to base: URL) async {
        guard let url = URL(string: "\(base.absoluteString)/api/rooms/\(roomState.roomCode)/chat") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(msg)
        _ = try? await session.data(for: req)
    }

    public func broadcastHostUpdate(track: Track?, position: Double, isPlaying: Bool) {
        guard isInRoom, isHost else { return }
        roomState.trackId = track?.id ?? ""
        roomState.trackTitle = track?.title ?? ""
        roomState.trackArtist = track?.artist ?? ""
        roomState.trackArtwork = track?.artwork ?? ""
        roomState.position = position
        roomState.isPlaying = isPlaying

        if let base = normalizedServerURL() {
            Task { @MainActor [weak self] in
                await self?.pushHostState(to: base)
            }
        }
    }

    private func normalizedServerURL() -> URL? {
        var raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.hasPrefix("http://") && !raw.hasPrefix("https://") {
            raw = "http://" + raw
        }
        while raw.hasSuffix("/") { raw.removeLast() }
        return URL(string: raw)
    }

    private func startSyncLoop() {
        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.isInRoom {
                if let base = self.normalizedServerURL() {
                    if self.isHost {
                        await self.pushHostState(to: base)
                    } else {
                        await self.pullRoomState(from: base, code: self.roomState.roomCode)
                    }
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func pushHostState(to base: URL) async {
        guard let url = URL(string: "\(base.absoluteString)/api/rooms/\(roomState.roomCode)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(roomState)
        _ = try? await session.data(for: req)
    }

    private func pullRoomState(from base: URL, code: String) async {
        guard let url = URL(string: "\(base.absoluteString)/api/rooms/\(code)") else { return }
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let remote = try? JSONDecoder().decode(ListenTogetherRoomState.self, from: data) else {
            return
        }
        let trackChanged = remote.trackId != roomState.trackId
        let existingIds = Set(chatMessages.map(\.id))
        roomState = remote
        for msg in remote.messages where !existingIds.contains(msg.id) {
            chatMessages.append(msg)
            if msg.isReaction, let sym = msg.reactionSymbol {
                triggerReactionBurst(symbolName: sym, sender: msg.sender)
            }
        }
        if chatMessages.count > 80 {
            chatMessages = Array(chatMessages.suffix(80))
        }
        roomState.messages = chatMessages
        if !remote.trackId.isEmpty && (trackChanged || abs(remote.position - roomState.position) > 3.0) {
            let track = Track(
                id: remote.trackId,
                title: remote.trackTitle,
                artist: remote.trackArtist,
                artwork: remote.trackArtwork
            )
            onRemoteSyncTrack?(track, remote.position, remote.isPlaying)
        }
    }
}

// MARK: - Last.fm & ListenBrainz Scrobble Manager

public struct ScrobbleConfig: Codable, Equatable, Sendable {
    public var lastFmEnabled: Bool
    public var lastFmApiKey: String
    public var lastFmApiSecret: String
    public var lastFmSessionKey: String
    public var listenBrainzEnabled: Bool
    public var listenBrainzToken: String

    public init(
        lastFmEnabled: Bool = false,
        lastFmApiKey: String = "",
        lastFmApiSecret: String = "",
        lastFmSessionKey: String = "",
        listenBrainzEnabled: Bool = false,
        listenBrainzToken: String = ""
    ) {
        self.lastFmEnabled = lastFmEnabled
        self.lastFmApiKey = lastFmApiKey
        self.lastFmApiSecret = lastFmApiSecret
        self.lastFmSessionKey = lastFmSessionKey
        self.listenBrainzEnabled = listenBrainzEnabled
        self.listenBrainzToken = listenBrainzToken
    }
}

@MainActor
public final class ScrobbleManager: ObservableObject {
    private static let defaultsKey = "ytm_mobile_next_scrobble_config"

    @Published public var config: ScrobbleConfig = ScrobbleConfig() {
        didSet {
            if let data = try? JSONEncoder().encode(config) {
                UserDefaults.standard.set(data, forKey: Self.defaultsKey)
            }
        }
    }
    @Published public private(set) var lastScrobbleStatus: String = "未上报"

    private let session: URLSession
    private var lastScrobbledTrackKey: String = ""

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        self.session = URLSession(configuration: cfg)
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(ScrobbleConfig.self, from: data) {
            self.config = decoded
        }
    }

    public func updateNowPlaying(track: Track) async {
        if config.lastFmEnabled,
           !config.lastFmApiKey.isEmpty,
           !config.lastFmApiSecret.isEmpty,
           !config.lastFmSessionKey.isEmpty {
            await postLastFm(method: "track.updateNowPlaying", track: track, timestamp: nil)
        }
        if config.listenBrainzEnabled, !config.listenBrainzToken.isEmpty {
            await postListenBrainz(track: track, listenType: "playing_now")
        }
    }

    public func scrobbleIfEligible(track: Track, playedSeconds: TimeInterval, duration: TimeInterval) async {
        let threshold = duration > 0 ? min(30.0, duration * 0.5) : 30.0
        guard playedSeconds >= threshold else { return }

        let key = "\(track.id)_\(Int(Date().timeIntervalSince1970 / 120))"
        guard key != lastScrobbledTrackKey else { return }
        lastScrobbledTrackKey = key

        var anySent = false
        if config.lastFmEnabled,
           !config.lastFmApiKey.isEmpty,
           !config.lastFmApiSecret.isEmpty,
           !config.lastFmSessionKey.isEmpty {
            let ok = await postLastFm(method: "track.scrobble", track: track, timestamp: Int(Date().timeIntervalSince1970))
            if ok { anySent = true }
        }
        if config.listenBrainzEnabled, !config.listenBrainzToken.isEmpty {
            let ok = await postListenBrainz(track: track, listenType: "single")
            if ok { anySent = true }
        }
        if anySent {
            lastScrobbleStatus = "已上报：\(track.title)"
        }
    }

    @discardableResult
    private func postLastFm(method: String, track: Track, timestamp: Int?) async -> Bool {
        guard let url = URL(string: "https://ws.audioscrobbler.com/2.0/") else { return false }
        var params: [String: String] = [
            "method": method,
            "api_key": config.lastFmApiKey,
            "sk": config.lastFmSessionKey,
            "artist": track.displayArtist,
            "track": track.title
        ]
        if let ts = timestamp {
            params["timestamp"] = String(ts)
        }
        let sortedSig = params.keys.sorted().map { "\($0)\(params[$0] ?? "")" }.joined() + config.lastFmApiSecret
        let digest = Insecure.MD5.hash(data: Data(sortedSig.utf8))
        let sig = digest.map { String(format: "%02x", $0) }.joined()
        params["api_sig"] = sig
        params["format"] = "json"

        var comps = URLComponents()
        comps.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        if let (_, resp) = try? await session.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            return true
        }
        return false
    }

    @discardableResult
    private func postListenBrainz(track: Track, listenType: String) async -> Bool {
        guard let url = URL(string: "https://api.listenbrainz.org/1/submit-listens") else { return false }
        var payloadItem: [String: Any] = [
            "track_metadata": [
                "artist_name": track.displayArtist,
                "track_name": track.title
            ]
        ]
        if listenType == "single" {
            payloadItem["listened_at"] = Int(Date().timeIntervalSince1970)
        }
        let body: [String: Any] = [
            "listen_type": listenType,
            "payload": [payloadItem]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Token \(config.listenBrainzToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        if let (_, resp) = try? await session.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            return true
        }
        return false
    }
}

// MARK: - External Playlist Import & Health Check

public struct ImportedTrackCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let rawLine: String
    public let query: String
    public var matchedTrack: Track?
    public var isDuplicate: Bool
    public var isUnavailable: Bool

    public init(
        id: String = UUID().uuidString,
        rawLine: String,
        query: String,
        matchedTrack: Track? = nil,
        isDuplicate: Bool = false,
        isUnavailable: Bool = false
    ) {
        self.id = id
        self.rawLine = rawLine
        self.query = query
        self.matchedTrack = matchedTrack
        self.isDuplicate = isDuplicate
        self.isUnavailable = isUnavailable
    }
}

public struct PlaylistImportDiagnostics: Sendable {
    public let totalParsed: Int
    public let matchedCount: Int
    public let duplicateCount: Int
    public let unavailableCount: Int

    public init(totalParsed: Int = 0, matchedCount: Int = 0, duplicateCount: Int = 0, unavailableCount: Int = 0) {
        self.totalParsed = totalParsed
        self.matchedCount = matchedCount
        self.duplicateCount = duplicateCount
        self.unavailableCount = unavailableCount
    }
}

public enum PlaylistImporter {
    public static func detectPlatformName(from input: String) -> String {
        let lower = input.lowercased()
        if lower.contains("open.spotify.com") || lower.contains("spotify:") { return "Spotify" }
        if lower.contains("music.163.com") { return "网易云音乐" }
        if lower.contains("y.qq.com") { return "QQ 音乐" }
        if lower.contains("music.apple.com") { return "Apple Music" }
        if lower.contains("youtube.com") || lower.contains("youtu.be") { return "YouTube" }
        return "文本歌单"
    }

    /// Parses URLs (Spotify / NetEase / QQ Music / Apple Music / YouTube) or plain text (`Title - Artist` lines).
    public static func parseInputLines(_ rawInput: String) async -> (playlistTitle: String, queries: [String]) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("导入歌单", []) }

        // If input is a single URL, try fetching page metadata / track titles
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           !trimmed.contains("\n") {
            let fetched = await extractEntriesFromURL(url)
            if !fetched.queries.isEmpty {
                return fetched
            }
        }

        // Plain text parsing: each non-empty line is "Title - Artist" or "1. Title - Artist"
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
                // Strip leading numbering like "1. " or "01) "
                s = s.replacingOccurrences(of: #"^\d+[\.\)\-\s]+"#, with: "", options: .regularExpression)
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        return ("导入歌单", lines)
    }

    private static func extractEntriesFromURL(_ url: URL) async -> (playlistTitle: String, queries: [String]) {
        let host = url.host?.lowercased() ?? ""
        var title = "\(detectPlatformName(from: url.absoluteString)) 歌单"

        // NetEase playlist API directly returns track list JSON
        if host.contains("163.com"),
           let idRange = url.absoluteString.range(of: #"id=(\d+)"#, options: .regularExpression) {
            let idStr = String(url.absoluteString[idRange]).replacingOccurrences(of: "id=", with: "")
            if let apiURL = URL(string: "https://music.163.com/api/playlist/detail?id=\(idStr)") {
                var req = URLRequest(url: apiURL)
                req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
                req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                if let (data, _) = try? await URLSession.shared.data(for: req),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let result = json["result"] as? [String: Any] {
                    if let name = result["name"] as? String, !name.isEmpty { title = name }
                    if let tracks = result["tracks"] as? [[String: Any]] {
                        let queries: [String] = tracks.prefix(80).compactMap { t in
                            guard let name = t["name"] as? String else { return nil }
                            let artists = (t["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: " ") ?? ""
                            return artists.isEmpty ? name : "\(name) - \(artists)"
                        }
                        if !queries.isEmpty { return (title, queries) }
                    }
                }
            }
        }

        // Generic HTML metadata scrape (Spotify / Apple Music / QQ / YouTube)
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let html = String(data: data, encoding: .utf8) else {
            return (title, [])
        }

        if let titleMatch = firstRegexCapture(in: html, pattern: #"<title[^>]*>([^<]+)</title>"#) {
            title = titleMatch.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Extract og:title or music:song / aria-label / JSON-LD track names
        var found: [String] = []
        let patterns = [
            #""name"\s*:\s*"([^"]{2,120})"\s*,\s*"byArtist"\s*:\s*\[?\s*\{\s*"@type"\s*:\s*"MusicGroup"\s*,\s*"name"\s*:\s*"([^"]{1,80})""#,
            #"<meta\s+property="music:song"\s+content="[^"]*"\s*/?>"#
        ]
        if let regex = try? NSRegularExpression(pattern: patterns[0], options: []) {
            let ns = html as NSString
            let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
            for m in matches.prefix(80) where m.numberOfRanges >= 3 {
                let song = ns.substring(with: m.range(at: 1))
                let artist = ns.substring(with: m.range(at: 2))
                found.append("\(song) - \(artist)")
            }
        }

        return (title, found)
    }

    private static func firstRegexCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    public static func diagnose(_ candidates: [ImportedTrackCandidate]) -> (updated: [ImportedTrackCandidate], diagnostics: PlaylistImportDiagnostics) {
        var seenTrackIds = Set<String>()
        var updated: [ImportedTrackCandidate] = []
        var matched = 0
        var dupes = 0
        var unavailable = 0

        for var item in candidates {
            if let track = item.matchedTrack {
                if seenTrackIds.contains(track.id) {
                    item.isDuplicate = true
                    dupes += 1
                } else {
                    seenTrackIds.insert(track.id)
                    item.isDuplicate = false
                }
                item.isUnavailable = false
                matched += 1
            } else {
                item.isDuplicate = false
                item.isUnavailable = true
                unavailable += 1
            }
            updated.append(item)
        }

        let diag = PlaylistImportDiagnostics(
            totalParsed: candidates.count,
            matchedCount: matched,
            duplicateCount: dupes,
            unavailableCount: unavailable
        )
        return (updated, diag)
    }
}
