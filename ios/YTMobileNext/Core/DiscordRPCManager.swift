import Combine
import Foundation
import Security

@MainActor
public final class DiscordRPCManager: ObservableObject {
    // MARK: - Constants

    private static let gatewayURL = URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!
    private static let applicationId = "1271273225120125040"
    private static let maxAssetCacheCount = 64
    private static let throttleIntervalSeconds: TimeInterval = 12.0
    private static let seekJumpThresholdSeconds: TimeInterval = 4.0

    private static let keychainService = "app.ytmdesk.ios.discord_rpc"
    private static let keychainAccount = "discord_user_token"

    private static let enabledKey = "ytm_mobile_next_discord_rpc_enabled"
    private static let showCoverKey = "ytm_mobile_next_discord_rpc_show_cover"
    private static let showProgressKey = "ytm_mobile_next_discord_rpc_show_progress"
    private static let hideDetailsKey = "ytm_mobile_next_discord_rpc_hide_details"
    private static let line1Key = "ytm_mobile_next_discord_rpc_line1"
    private static let line2Key = "ytm_mobile_next_discord_rpc_line2"
    private static let line3Key = "ytm_mobile_next_discord_rpc_line3"

    // MARK: - Persisted Settings

    @Published public var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            handleEnabledChanged()
        }
    }

    @Published public var showCover: Bool {
        didSet {
            UserDefaults.standard.set(showCover, forKey: Self.showCoverKey)
            scheduleSettingsRefresh()
        }
    }

    @Published public var showProgress: Bool {
        didSet {
            UserDefaults.standard.set(showProgress, forKey: Self.showProgressKey)
            scheduleSettingsRefresh()
        }
    }

    @Published public var hideDetails: Bool {
        didSet {
            UserDefaults.standard.set(hideDetails, forKey: Self.hideDetailsKey)
            scheduleSettingsRefresh()
        }
    }

    @Published public var line1: String {
        didSet {
            UserDefaults.standard.set(line1, forKey: Self.line1Key)
            scheduleSettingsRefresh()
        }
    }

    @Published public var line2: String {
        didSet {
            UserDefaults.standard.set(line2, forKey: Self.line2Key)
            scheduleSettingsRefresh()
        }
    }

    @Published public var line3: String {
        didSet {
            UserDefaults.standard.set(line3, forKey: Self.line3Key)
            scheduleSettingsRefresh()
        }
    }

    // MARK: - Live Status

    @Published public var statusText: String = "未启用"
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var hasToken: Bool = false
    @Published public private(set) var lastError: String?

    public var maskedTokenPreview: String {
        guard !token.isEmpty else { return "未配置" }
        if token.count <= 12 {
            return String(repeating: "*", count: token.count)
        }
        let prefixPart = token.prefix(6)
        let suffixPart = token.suffix(4)
        return "\(prefixPart)...\(suffixPart)"
    }

    // MARK: - Private State

    private var token: String = ""
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?

    private var lastSequence: Int?
    private var isIdentified: Bool = false
    private var authFailed: Bool = false
    private var reconnectAttempt: Int = 0

    // Asset cache (bounded FIFO at 64 entries)
    private var externalAssetCache: [String: String] = [:]
    private var externalAssetCacheOrder: [String] = []

    // Playback snapshot & throttle state
    private struct PlaybackSnapshot {
        var track: Track?
        var position: Double
        var duration: Double
        var isPlaying: Bool
        var rate: Double
        var capturedAt: Date
    }

    private struct SentPresenceSignature: Equatable {
        let trackId: String?
        let isPlaying: Bool
        let showCover: Bool
        let showProgress: Bool
        let hideDetails: Bool
        let line1: String
        let line2: String
        let line3: String
        let rateBucket: Int
    }

    private var latestSnapshot: PlaybackSnapshot?
    private var lastSentSignature: SentPresenceSignature?
    private var lastSentAt: Date?
    private var lastSentPosition: Double = 0
    private var lastSentRate: Double = 1.0
    private var hasClearedPresence: Bool = true

    // MARK: - Init

    public init() {
        let defaults = UserDefaults.standard
        self.enabled = defaults.bool(forKey: Self.enabledKey)
        self.showCover = defaults.object(forKey: Self.showCoverKey) == nil
            ? true
            : defaults.bool(forKey: Self.showCoverKey)
        self.showProgress = defaults.object(forKey: Self.showProgressKey) == nil
            ? true
            : defaults.bool(forKey: Self.showProgressKey)
        self.hideDetails = defaults.bool(forKey: Self.hideDetailsKey)
        self.line1 = defaults.string(forKey: Self.line1Key) ?? "{title}"
        self.line2 = defaults.string(forKey: Self.line2Key) ?? "{artist}"
        self.line3 = defaults.string(forKey: Self.line3Key) ?? "{album}"

        let savedToken = Self.loadTokenFromKeychain()
        self.token = savedToken
        self.hasToken = !savedToken.isEmpty

        if !self.enabled {
            self.statusText = "未启用"
        } else if !self.hasToken {
            self.statusText = "未配置 Token"
        } else {
            self.statusText = "等待播放..."
        }
    }

    // MARK: - Public Token & Template Management

    public func setToken(_ rawToken: String) {
        let cleaned = Self.sanitizeToken(rawToken)
        guard !cleaned.isEmpty else {
            clearToken()
            return
        }
        token = cleaned
        hasToken = true
        authFailed = false
        lastError = nil
        reconnectAttempt = 0
        Self.saveTokenToKeychain(cleaned)

        if enabled {
            disconnect(clearRemotePresence: false, preserveStatus: true)
            connect()
        } else {
            statusText = "Token 已保存（未启用）"
        }
    }

    public func clearToken() {
        disconnect(clearRemotePresence: true, preserveStatus: false)
        token = ""
        hasToken = false
        authFailed = false
        lastError = nil
        externalAssetCache.removeAll()
        externalAssetCacheOrder.removeAll()
        Self.deleteTokenFromKeychain()
        statusText = enabled ? "未配置 Token" : "未启用"
    }

    public func resetTemplates() {
        line1 = "{title}"
        line2 = "{artist}"
        line3 = "{album}"
    }

    // MARK: - Public Playback Update API

    public func update(
        track: Track?,
        position: Double,
        duration: Double,
        isPlaying: Bool,
        rate: Double = 1.0
    ) {
        let now = Date()
        let safeRate = rate > 0.1 ? rate : 1.0
        latestSnapshot = PlaybackSnapshot(
            track: track,
            position: max(0, position),
            duration: max(0, duration),
            isPlaying: isPlaying,
            rate: safeRate,
            capturedAt: now
        )

        guard enabled else { return }
        guard !token.isEmpty else {
            statusText = "未配置 Token"
            return
        }
        guard !authFailed else { return }

        if webSocketTask == nil {
            if isPlaying && track != nil {
                connect()
            }
            return
        }

        guard isConnected && isIdentified else { return }

        if !isPlaying || track == nil {
            if !hasClearedPresence {
                sendClearPresence()
            }
            return
        }

        let signature = makeSignature(track: track, isPlaying: isPlaying, rate: safeRate)
        let shouldForceSend: Bool
        if lastSentSignature != signature {
            shouldForceSend = true
        } else if let sentAt = lastSentAt {
            let elapsed = now.timeIntervalSince(sentAt)
            let expectedPos = lastSentPosition + elapsed * lastSentRate
            let seekDelta = abs(position - expectedPos)
            shouldForceSend = seekDelta > Self.seekJumpThresholdSeconds || elapsed >= Self.throttleIntervalSeconds
        } else {
            shouldForceSend = true
        }

        guard shouldForceSend else { return }
        pushCurrentSnapshot(force: false)
    }

    // MARK: - Gateway Lifecycle

    public func connect() {
        guard enabled else {
            statusText = "未启用"
            return
        }
        guard !token.isEmpty else {
            statusText = "未配置 Token"
            return
        }
        guard !authFailed else {
            statusText = "Token 无效，请重新登录"
            return
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil

        isConnected = false
        isIdentified = false
        lastSequence = nil
        statusText = "正在连接 Discord Gateway..."

        let task = URLSession.shared.webSocketTask(with: Self.gatewayURL)
        webSocketTask = task
        task.resume()

        receiveTask = Task { @MainActor [weak self] in
            await self?.receiveLoop(for: task)
        }
    }

    public func disconnect(clearRemotePresence: Bool = true, preserveStatus: Bool = false) {
        if clearRemotePresence && isConnected && isIdentified {
            sendClearPresenceSync()
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        presenceTask?.cancel()
        presenceTask = nil

        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil

        isConnected = false
        isIdentified = false
        lastSequence = nil
        lastSentSignature = nil
        lastSentAt = nil
        hasClearedPresence = true

        if !preserveStatus {
            if !enabled {
                statusText = "未启用"
            } else if !hasToken {
                statusText = "未配置 Token"
            } else if authFailed {
                statusText = "Token 无效，请重新登录"
            } else {
                statusText = "已断开"
            }
        }
    }

    private func handleEnabledChanged() {
        if enabled {
            authFailed = false
            lastError = nil
            reconnectAttempt = 0
            guard !token.isEmpty else {
                statusText = "未配置 Token"
                return
            }
            connect()
        } else {
            disconnect(clearRemotePresence: true, preserveStatus: false)
        }
    }

    private func scheduleSettingsRefresh() {
        guard enabled, isConnected, isIdentified else { return }
        pushCurrentSnapshot(force: true)
    }

    // MARK: - WebSocket Receive & Dispatch

    private func receiveLoop(for task: URLSessionWebSocketTask) async {
        while !Task.isCancelled && webSocketTask === task {
            do {
                let message = try await task.receive()
                guard webSocketTask === task else { return }
                switch message {
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        handleGatewayData(data, on: task)
                    }
                case .data(let data):
                    handleGatewayData(data, on: task)
                @unknown default:
                    break
                }
            } catch {
                guard webSocketTask === task else { return }
                handleSocketClosed(task: task, error: error)
                return
            }
        }
    }

    private func handleGatewayData(_ data: Data, on task: URLSessionWebSocketTask) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        if let seq = json["s"] as? Int {
            lastSequence = seq
        }

        guard let op = json["op"] as? Int else { return }

        switch op {
        case 10: // Hello
            let d = json["d"] as? [String: Any]
            let intervalMs: Double
            if let num = d?["heartbeat_interval"] as? Double {
                intervalMs = num
            } else if let intNum = d?["heartbeat_interval"] as? Int {
                intervalMs = Double(intNum)
            } else {
                intervalMs = 41250
            }
            startHeartbeat(intervalMs: intervalMs, for: task)
            sendIdentify(on: task)

        case 1: // Heartbeat requested
            sendHeartbeat(on: task)

        case 11: // Heartbeat ACK
            break

        case 0: // Dispatch
            let eventName = json["t"] as? String ?? ""
            if eventName == "READY" {
                isConnected = true
                isIdentified = true
                reconnectAttempt = 0
                lastError = nil
                statusText = "已连接 Discord"
                lastSentSignature = nil
                pushCurrentSnapshot(force: true)
            }

        case 7, 9: // Reconnect / Invalid Session
            handleSocketClosed(task: task, error: nil)

        default:
            break
        }
    }

    private func handleSocketClosed(task: URLSessionWebSocketTask, error: Error?) {
        guard webSocketTask === task else { return }

        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        presenceTask?.cancel()
        presenceTask = nil

        let closeCode = task.closeCode.rawValue
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        isConnected = false
        isIdentified = false

        if closeCode == 4004 {
            authFailed = true
            lastError = "Discord Token 无效或已过期 (4004)"
            statusText = "Token 无效，请重新登录"
            return
        }

        guard enabled, !token.isEmpty, !authFailed else {
            statusText = enabled ? "未配置 Token" : "未启用"
            return
        }

        reconnectAttempt += 1
        let delaySeconds = min(30.0, Double(1 << min(reconnectAttempt, 5)))
        if let error {
            lastError = error.localizedDescription
        }
        statusText = "连接断开，\(Int(delaySeconds))s 后重连..."

        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            let ns = UInt64(delaySeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self, self.enabled, !self.token.isEmpty, !self.authFailed else {
                return
            }
            self.connect()
        }
    }

    // MARK: - Heartbeat & Identify

    private func startHeartbeat(intervalMs: Double, for task: URLSessionWebSocketTask) {
        heartbeatTask?.cancel()
        let clampedMs = max(5000.0, intervalMs)
        let intervalNs = UInt64(clampedMs * 1_000_000)

        heartbeatTask = Task { @MainActor [weak self] in
            // Initial jittered beat recommended by Discord Gateway spec
            let jitterNs = UInt64(Double(intervalNs) * Double.random(in: 0.15...0.5))
            try? await Task.sleep(nanoseconds: jitterNs)
            while !Task.isCancelled {
                guard let self, self.webSocketTask === task else { return }
                self.sendHeartbeat(on: task)
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func sendHeartbeat(on task: URLSessionWebSocketTask) {
        let payload: [String: Any] = [
            "op": 1,
            "d": lastSequence ?? NSNull()
        ]
        sendJSON(payload, on: task)
    }

    private func sendIdentify(on task: URLSessionWebSocketTask) {
        statusText = "正在验证 Discord 身份..."
        let payload: [String: Any] = [
            "op": 2,
            "d": [
                "token": token,
                "capabilities": 0,
                "properties": [
                    "os": "iOS",
                    "browser": "Discord iOS",
                    "device": "iPhone"
                ],
                "presence": [
                    "status": "online",
                    "since": 0,
                    "activities": [],
                    "afk": false
                ]
            ]
        ]
        sendJSON(payload, on: task)
    }

    // MARK: - Presence Construction & Sending

    private func pushCurrentSnapshot(force: Bool) {
        guard enabled, isConnected, isIdentified, let task = webSocketTask else { return }
        guard let snapshot = latestSnapshot, snapshot.isPlaying, let track = snapshot.track else {
            if force || !hasClearedPresence {
                sendClearPresence()
            }
            return
        }

        let signature = makeSignature(track: track, isPlaying: snapshot.isPlaying, rate: snapshot.rate)
        lastSentSignature = signature
        lastSentAt = Date()
        lastSentPosition = snapshot.position
        lastSentRate = snapshot.rate
        hasClearedPresence = false

        let shouldResolveCover = showCover && !hideDetails
        let coverURL = shouldResolveCover ? track.fallbackArtworkURL?.absoluteString : nil
        let capturedShowCover = showCover
        let capturedShowProgress = showProgress
        let capturedHideDetails = hideDetails
        let capturedLine1 = line1
        let capturedLine2 = line2
        let capturedLine3 = line3

        presenceTask?.cancel()
        presenceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var externalImage: String?
            if let coverURL, !coverURL.isEmpty {
                externalImage = await self.resolveExternalAsset(for: coverURL)
            }
            guard !Task.isCancelled, self.webSocketTask === task, self.isConnected, self.isIdentified else {
                return
            }

            let elapsedSinceCapture = max(0, Date().timeIntervalSince(snapshot.capturedAt))
            let currentPos = snapshot.position + elapsedSinceCapture * snapshot.rate
            let activity = self.buildActivity(
                track: track,
                position: currentPos,
                duration: snapshot.duration,
                rate: snapshot.rate,
                externalImage: externalImage,
                showCover: capturedShowCover,
                showProgress: capturedShowProgress,
                hideDetails: capturedHideDetails,
                line1: capturedLine1,
                line2: capturedLine2,
                line3: capturedLine3
            )

            let payload: [String: Any] = [
                "op": 3,
                "d": [
                    "since": 0,
                    "activities": [activity],
                    "status": "online",
                    "afk": false
                ]
            ]
            self.sendJSON(payload, on: task)
            self.statusText = capturedHideDetails
                ? "已同步：YouTube Music"
                : "已同步：\(track.title)"
        }
    }

    private func buildActivity(
        track: Track,
        position: Double,
        duration: Double,
        rate: Double,
        externalImage: String?,
        showCover: Bool,
        showProgress: Bool,
        hideDetails: Bool,
        line1: String,
        line2: String,
        line3: String
    ) -> [String: Any] {
        var activity: [String: Any] = [
            "name": "YouTube Music",
            "type": 2,
            "application_id": Self.applicationId
        ]

        if hideDetails {
            activity["details"] = "Listening to YouTube Music"
            return activity
        }

        let rendered1 = renderTemplate(line1, track: track)
        let rendered2 = renderTemplate(line2, track: track)
        let rendered3 = renderTemplate(line3, track: track)

        activity["details"] = rendered1.isEmpty ? clampDiscordText(track.title) : rendered1
        if !rendered2.isEmpty {
            activity["state"] = rendered2
        }

        if showCover {
            var assets: [String: Any] = [:]
            if let externalImage, !externalImage.isEmpty {
                assets["large_image"] = externalImage
            }
            if !rendered3.isEmpty {
                assets["large_text"] = rendered3
            }
            if !assets.isEmpty {
                activity["assets"] = assets
            }
        }

        if showProgress {
            let safeRate = max(0.25, rate)
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
            let elapsedMs = Int64((max(0, position) / safeRate) * 1000.0)
            let startMs = nowMs - elapsedMs
            let effectiveDuration = duration > 0 ? duration : (track.durationSeconds ?? 0)
            if effectiveDuration > 0 {
                let remaining = max(0, effectiveDuration - position)
                let endMs = nowMs + Int64((remaining / safeRate) * 1000.0)
                activity["timestamps"] = [
                    "start": startMs,
                    "end": endMs
                ]
            } else {
                activity["timestamps"] = [
                    "start": startMs
                ]
            }
        }

        return activity
    }

    private func sendClearPresence() {
        presenceTask?.cancel()
        presenceTask = nil
        sendClearPresenceSync()
        if isConnected {
            statusText = "已连接（已暂停）"
        }
    }

    private func sendClearPresenceSync() {
        guard let task = webSocketTask else { return }
        hasClearedPresence = true
        lastSentSignature = nil
        let payload: [String: Any] = [
            "op": 3,
            "d": [
                "since": 0,
                "activities": [],
                "status": "online",
                "afk": false
            ]
        ]
        sendJSON(payload, on: task)
    }

    private func sendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { _ in }
    }

    // MARK: - External Assets Resolution (Artwork -> mp:...)

    private func resolveExternalAsset(for artworkURL: String) async -> String? {
        if let cached = externalAssetCache[artworkURL] {
            return cached
        }
        guard !token.isEmpty,
              let endpoint = URL(string: "https://discord.com/api/v9/applications/\(Self.applicationId)/external-assets") else {
            return nil
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue(token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["urls": [artworkURL]])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let first = array.first,
                  let path = first["external_asset_path"] as? String,
                  !path.isEmpty else {
                return nil
            }
            let mapped = path.hasPrefix("mp:") ? path : "mp:\(path)"
            cacheExternalAsset(url: artworkURL, mapped: mapped)
            return mapped
        } catch {
            return nil
        }
    }

    private func cacheExternalAsset(url: String, mapped: String) {
        if externalAssetCache[url] == nil {
            if externalAssetCacheOrder.count >= Self.maxAssetCacheCount,
               let oldest = externalAssetCacheOrder.first {
                externalAssetCacheOrder.removeFirst()
                externalAssetCache.removeValue(forKey: oldest)
            }
            externalAssetCacheOrder.append(url)
        }
        externalAssetCache[url] = mapped
    }

    // MARK: - Helpers

    private func makeSignature(track: Track?, isPlaying: Bool, rate: Double) -> SentPresenceSignature {
        SentPresenceSignature(
            trackId: track?.id,
            isPlaying: isPlaying,
            showCover: showCover,
            showProgress: showProgress,
            hideDetails: hideDetails,
            line1: line1,
            line2: line2,
            line3: line3,
            rateBucket: Int((rate * 100).rounded())
        )
    }

    private func renderTemplate(_ template: String, track: Track) -> String {
        let resolved = template
            .replacingOccurrences(of: "{title}", with: track.title)
            .replacingOccurrences(of: "{artist}", with: track.displayArtist)
            .replacingOccurrences(of: "{album}", with: "YouTube Music")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clampDiscordText(resolved)
    }

    private func clampDiscordText(_ text: String) -> String {
        if text.count <= 128 { return text }
        return String(text.prefix(125)) + "..."
    }

    private static func sanitizeToken(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - iOS Keychain Storage

    private static func loadTokenFromKeychain() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    private static func saveTokenToKeychain(_ value: String) {
        deleteTokenFromKeychain()
        guard let data = value.data(using: .utf8) else { return }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func deleteTokenFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
