import Compression
import Foundation

public actor LyricsManager {
    private static let pinnedSourcesKey = "ytm_mobile_next_pinned_lyric_sources"
    private static let timingOverridesKey = "ytm_mobile_next_lyric_timing_overrides"
    private static let betterLyricsVerifyDateKey = "ytm_mobile_next_better_lyrics_verify_date"
    private static let betterLyricsHealthyKey = "ytm_mobile_next_better_lyrics_healthy"

    private static let amllIndexCacheFile = "amll_raw_lyrics_index.jsonl"
    private static let amllIndexTTL: TimeInterval = 24 * 60 * 60
    private static let amllIndexURLs = [
        "https://cdn.jsdelivr.net/gh/Steve-xmh/amll-ttml-db@main/metadata/raw-lyrics-index.jsonl",
        "https://raw.githubusercontent.com/Steve-xmh/amll-ttml-db/main/metadata/raw-lyrics-index.jsonl"
    ]
    private static let amllRawBaseURLs = [
        "https://cdn.jsdelivr.net/gh/Steve-xmh/amll-ttml-db@main/raw-lyrics/",
        "https://raw.githubusercontent.com/Steve-xmh/amll-ttml-db/main/raw-lyrics/"
    ]
    private static let kugouXorKey: [UInt8] = [
        64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105
    ]

    private struct AMLLIndexEntry: Sendable {
        let fileName: String
        let normalizedTitles: [String]
        let normalizedArtists: [String]
    }

    private let session: URLSession
    private var amllIndex: [AMLLIndexEntry]?
    private var memoryCache: [String: LyricsData] = [:]
    private var edgeToken: (token: String, expiresAt: Date)?
    private var pinnedSources: [String: LyricSource]
    private var timingOverrides: [String: LyricTimingOverride]

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: config)

        if let data = UserDefaults.standard.data(forKey: Self.pinnedSourcesKey),
           let decoded = try? JSONDecoder().decode([String: LyricSource].self, from: data) {
            self.pinnedSources = decoded
        } else {
            self.pinnedSources = [:]
        }

        if let data = UserDefaults.standard.data(forKey: Self.timingOverridesKey),
           let decoded = try? JSONDecoder().decode([String: LyricTimingOverride].self, from: data) {
            self.timingOverrides = decoded
        } else {
            self.timingOverrides = [:]
        }
    }

    // MARK: - Pinned Sources & Timing Overrides

    public func pinnedSource(for trackId: String) -> LyricSource {
        pinnedSources[trackId] ?? .auto
    }

    public func setPinnedSource(_ source: LyricSource, for trackId: String) {
        if source == .auto {
            pinnedSources.removeValue(forKey: trackId)
        } else {
            pinnedSources[trackId] = source
        }
        memoryCache.removeValue(forKey: trackId)
        if let data = try? JSONEncoder().encode(pinnedSources) {
            UserDefaults.standard.set(data, forKey: Self.pinnedSourcesKey)
        }
    }

    public func timingOverride(for trackId: String) -> LyricTimingOverride {
        timingOverrides[trackId] ?? LyricTimingOverride()
    }

    public func setTimingOverride(_ override: LyricTimingOverride, for trackId: String) {
        if override.isDefault {
            timingOverrides.removeValue(forKey: trackId)
        } else {
            timingOverrides[trackId] = override
        }
        if let data = try? JSONEncoder().encode(timingOverrides) {
            UserDefaults.standard.set(data, forKey: Self.timingOverridesKey)
        }
    }

    public func invalidateMemoryCache(for trackId: String? = nil) {
        if let trackId {
            memoryCache.removeValue(forKey: trackId)
        } else {
            memoryCache.removeAll()
        }
    }

    // MARK: - Daily Auto-Verify Better Lyrics

    public func lastBetterLyricsVerifyDate() -> String {
        UserDefaults.standard.string(forKey: Self.betterLyricsVerifyDateKey) ?? ""
    }

    public func isBetterLyricsHealthy() -> Bool {
        if UserDefaults.standard.object(forKey: Self.betterLyricsHealthyKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: Self.betterLyricsHealthyKey)
    }

    @discardableResult
    public func verifyBetterLyricsDailyIfNeeded(force: Bool = false) async -> (date: String, healthy: Bool) {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())

        if !force, lastBetterLyricsVerifyDate() == today {
            return (today, isBetterLyricsHealthy())
        }

        var healthy = false
        if let url = URL(string: "https://lyrics-api.boidu.dev/getLyrics?s=Lemon&a=Kenshi%20Yonezu&d=255") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            req.setValue("YTMobileNext-iOS/1.1.7", forHTTPHeaderField: "User-Agent")
            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...404).contains(http.statusCode) {
                healthy = true
            }
        }

        UserDefaults.standard.set(today, forKey: Self.betterLyricsVerifyDateKey)
        UserDefaults.standard.set(healthy, forKey: Self.betterLyricsHealthyKey)
        return (today, healthy)
    }

    // MARK: - Multi-Source Fetch (6 Sources)

    public func fetchLyrics(
        for track: Track,
        cached: LyricsData?,
        preferredSource: LyricSource? = nil,
        ytmClient: YTMClient? = nil,
        targetLanguage: AppLanguage = .zhHans,
        forceRefresh: Bool = false
    ) async -> LyricsData? {
        let effectiveSource = preferredSource ?? pinnedSource(for: track.id)

        if !forceRefresh {
            if let mem = memoryCache[track.id] {
                return mem
            }
            if let cached, !cached.lines.isEmpty {
                memoryCache[track.id] = cached
                return cached
            }
        }

        let order: [LyricSource]
        if effectiveSource != .auto {
            order = [effectiveSource]
        } else {
            order = [.amll, .kugou, .betterLyrics, .unison, .lrclib, .youtubeNative]
        }

        for source in order {
            if let raw = await fetchFromSource(source, track: track, ytmClient: ytmClient) {
                let processed = await postProcessLyrics(raw, track: track, targetLanguage: targetLanguage)
                memoryCache[track.id] = processed
                return processed
            }
        }

        return nil
    }

    private func fetchFromSource(_ source: LyricSource, track: Track, ytmClient: YTMClient?) async -> LyricsData? {
        switch source {
        case .auto:
            return nil
        case .amll:
            return await fetchFromAMLL(track: track)
        case .kugou:
            return await fetchFromKugouKRC(track: track)
        case .betterLyrics:
            return await fetchFromBetterLyrics(track: track)
        case .unison:
            return await fetchFromNetEase(track: track)
        case .lrclib:
            return await fetchFromLRCLIB(track: track)
        case .youtubeNative:
            guard let ytmClient else { return nil }
            return try? await ytmClient.fetchYouTubeLyrics(videoId: track.id)
        }
    }

    // MARK: - Kugou KRC (XOR + Apple Compression zlib inflate)

    private func fetchFromKugouKRC(track: Track) async -> LyricsData? {
        let title = cleanTitleForSearch(track.title)
        let artist = primaryArtist(track.artist)
        let keyword = artist.isEmpty ? title : "\(artist) - \(title)"
        guard !keyword.isEmpty else { return nil }

        let durationMs = Int((track.durationSeconds ?? 0) * 1000)
        var searchComps = URLComponents(string: "https://lyrics.kugou.com/search")
        searchComps?.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "mobi"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "duration", value: durationMs > 0 ? String(durationMs) : "")
        ]
        guard let searchURL = searchComps?.url else { return nil }
        guard let (searchData, searchResp) = try? await session.data(from: searchURL),
              let http = searchResp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let searchJSON = try? JSONSerialization.jsonObject(with: searchData) as? [String: Any],
              let candidates = searchJSON["candidates"] as? [[String: Any]],
              let best = candidates.first,
              let id = best["id"] as? String,
              let accesskey = best["accesskey"] as? String else {
            return nil
        }

        var dlComps = URLComponents(string: "https://lyrics.kugou.com/download")
        dlComps?.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "accesskey", value: accesskey),
            URLQueryItem(name: "fmt", value: "krc"),
            URLQueryItem(name: "charset", value: "utf8")
        ]
        guard let dlURL = dlComps?.url else { return nil }
        guard let (dlData, dlResp) = try? await session.data(from: dlURL),
              let dlHttp = dlResp as? HTTPURLResponse,
              (200...299).contains(dlHttp.statusCode),
              let dlJSON = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any],
              let base64Content = dlJSON["content"] as? String,
              let rawBytes = Data(base64Encoded: base64Content),
              let krcText = decodeKRC(rawBytes) else {
            return nil
        }

        let parsed = parseKRC(krcText)
        guard !parsed.isEmpty else { return nil }
        return LyricsData(
            trackId: track.id,
            lines: parsed,
            isSynced: true,
            source: "Kugou KRC"
        )
    }

    private func decodeKRC(_ raw: Data) -> String? {
        guard raw.count > 4 else { return nil }
        let bytes = [UInt8](raw)
        // Skip 4-byte "krc1" header
        let payload = Array(bytes.dropFirst(4))
        var xored = [UInt8](repeating: 0, count: payload.count)
        let key = Self.kugouXorKey
        for i in 0..<payload.count {
            xored[i] = payload[i] ^ key[i % key.count]
        }

        // Apple COMPRESSION_ZLIB expects raw deflate (strip 2-byte zlib header 0x78 .. if present)
        if xored.count > 2 && xored[0] == 0x78 {
            if let inflated = inflateZlib(Array(xored.dropFirst(2))),
               let text = String(data: inflated, encoding: .utf8) {
                return text
            }
        }
        if let inflated = inflateZlib(xored),
           let text = String(data: inflated, encoding: .utf8) {
            return text
        }
        return nil
    }

    private func inflateZlib(_ input: [UInt8]) -> Data? {
        guard !input.isEmpty else { return nil }
        let dstCapacity = max(65_536, input.count * 12)
        var dstBuffer = [UInt8](repeating: 0, count: dstCapacity)
        let decodedSize = input.withUnsafeBytes { srcPtr -> Int in
            guard let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(
                &dstBuffer,
                dstCapacity,
                srcBase,
                input.count,
                nil,
                COMPRESSION_ZLIB
            )
        }
        guard decodedSize > 0 else { return nil }
        return Data(dstBuffer.prefix(decodedSize))
    }

    private func parseKRC(_ krc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let linePattern = #"^\[(\d+),(\d+)\](.*)$"#
        guard let lineRegex = try? NSRegularExpression(pattern: linePattern) else { return [] }

        for rawLine in krc.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            guard let m = lineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges >= 4 else { continue }
            guard let startMs = Double(ns.substring(with: m.range(at: 1))) else { continue }
            let body = ns.substring(with: m.range(at: 3))
            // Strip KRC word-level timing tags like <0,240,0>
            let cleanText = body
                .replacingOccurrences(of: #"<\d+,\d+,\d+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }
            lines.append(LyricLine(time: startMs / 1000.0, text: cleanText))
        }
        return lines.sorted { $0.time < $1.time }
    }

    // MARK: - Better Lyrics

    private func fetchFromBetterLyrics(track: Track) async -> LyricsData? {
        let title = cleanTitleForSearch(track.title)
        let artist = primaryArtist(track.artist)
        guard !title.isEmpty else { return nil }

        var comps = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics")
        var items = [
            URLQueryItem(name: "s", value: title),
            URLQueryItem(name: "a", value: artist)
        ]
        if let dur = track.durationSeconds, dur > 0 {
            items.append(URLQueryItem(name: "d", value: String(Int(dur.rounded()))))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue("YTMobileNext-iOS/1.1.7", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let ttml = json["ttml"] as? String, !ttml.isEmpty {
            let lines = parseTTML(ttml)
            if !lines.isEmpty {
                return LyricsData(trackId: track.id, lines: lines, isSynced: true, source: "Better Lyrics")
            }
        }
        if let synced = json["syncedLyrics"] as? String, !synced.isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty {
                return LyricsData(trackId: track.id, lines: lines, isSynced: true, source: "Better Lyrics")
            }
        }
        return nil
    }

    // MARK: - AMLL TTML DB

    private func fetchFromAMLL(track: Track) async -> LyricsData? {
        let entries = await loadAMLLIndex()
        guard !entries.isEmpty else { return nil }

        let targetTitle = normalizeMatchKey(cleanTitleForSearch(track.title))
        let targetArtist = normalizeMatchKey(primaryArtist(track.artist))
        guard !targetTitle.isEmpty else { return nil }

        var bestEntry: AMLLIndexEntry?
        var bestScore = 0

        for entry in entries {
            let titleMatch = entry.normalizedTitles.contains { $0 == targetTitle }
            let partialTitle = !titleMatch && entry.normalizedTitles.contains { $0.contains(targetTitle) || targetTitle.contains($0) }
            guard titleMatch || partialTitle else { continue }

            var score = titleMatch ? 10 : 5
            if !targetArtist.isEmpty {
                if entry.normalizedArtists.contains(where: { $0 == targetArtist }) {
                    score += 10
                } else if entry.normalizedArtists.contains(where: { $0.contains(targetArtist) || targetArtist.contains($0) }) {
                    score += 6
                }
            }
            if score > bestScore {
                bestScore = score
                bestEntry = entry
            }
            if bestScore >= 20 { break }
        }

        guard let matched = bestEntry, bestScore >= 10 else { return nil }
        guard let encodedFile = matched.fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }

        for base in Self.amllRawBaseURLs {
            guard let url = URL(string: base + encodedFile) else { continue }
            guard let (data, resp) = try? await session.data(from: url),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let xml = String(data: data, encoding: .utf8) else {
                continue
            }
            let lines = parseTTML(xml)
            if !lines.isEmpty {
                return LyricsData(
                    trackId: track.id,
                    lines: lines,
                    isSynced: true,
                    source: "AMLL TTML",
                    plainText: lines.map(\.text).joined(separator: "\n")
                )
            }
        }
        return nil
    }

    private func loadAMLLIndex() async -> [AMLLIndexEntry] {
        if let amllIndex { return amllIndex }

        let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Self.amllIndexCacheFile)

        var rawData: Data?
        if let attrs = try? FileManager.default.attributesOfItem(atPath: cacheURL.path),
           let modified = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < Self.amllIndexTTL,
           let diskData = try? Data(contentsOf: cacheURL),
           !diskData.isEmpty {
            rawData = diskData
        }

        if rawData == nil {
            for urlStr in Self.amllIndexURLs {
                guard let url = URL(string: urlStr) else { continue }
                if let (data, resp) = try? await session.data(from: url),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   !data.isEmpty {
                    rawData = data
                    try? data.write(to: cacheURL, options: .atomic)
                    break
                }
            }
        }

        guard let data = rawData, let content = String(data: data, encoding: .utf8) else {
            return []
        }

        var parsed: [AMLLIndexEntry] = []
        content.enumerateLines { line, _ in
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let fileName = obj["rawLyricFile"] as? String,
                  let metadata = obj["metadata"] as? [[Any]] else {
                return
            }
            var titles: [String] = []
            var artists: [String] = []
            for pair in metadata {
                guard pair.count >= 2, let key = pair[0] as? String, let values = pair[1] as? [String] else { continue }
                if key == "musicName" {
                    titles.append(contentsOf: values.map { Self.normalizeMatchKeyStatic($0) })
                } else if key == "artists" {
                    artists.append(contentsOf: values.map { Self.normalizeMatchKeyStatic($0) })
                }
            }
            if !titles.isEmpty {
                parsed.append(AMLLIndexEntry(fileName: fileName, normalizedTitles: titles, normalizedArtists: artists))
            }
        }
        self.amllIndex = parsed
        return parsed
    }

    private func parseTTML(_ xml: String) -> [LyricLine] {
        guard let pRegex = try? NSRegularExpression(
            pattern: #"<p\b([^>]*)>([\s\S]*?)</p>"#,
            options: [.caseInsensitive]
        ) else { return [] }

        let ns = xml as NSString
        let matches = pRegex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        var lines: [LyricLine] = []

        for match in matches {
            let attrs = ns.substring(with: match.range(at: 1))
            let inner = ns.substring(with: match.range(at: 2))
            guard let beginStr = extractAttribute("begin", from: attrs),
                  let time = parseTTMLTime(beginStr) else { continue }

            var translation: String?
            var mainInner = inner
            if let transRegex = try? NSRegularExpression(
                pattern: #"<span\b[^>]*ttm:role="x-translation"[^>]*>([\s\S]*?)</span>"#,
                options: [.caseInsensitive]
            ) {
                let innerNS = mainInner as NSString
                let tMatches = transRegex.matches(in: mainInner, range: NSRange(location: 0, length: innerNS.length))
                if let firstT = tMatches.first {
                    let rawT = stripXMLTags(innerNS.substring(with: firstT.range(at: 1)))
                    let cleanedT = normalizeNFKC(rawT)
                    if !cleanedT.isEmpty {
                        translation = cleanedT
                    }
                    mainInner = transRegex.stringByReplacingMatches(
                        in: mainInner,
                        range: NSRange(location: 0, length: innerNS.length),
                        withTemplate: ""
                    )
                }
            }

            // Strip romanization spans from main text
            if let romaRegex = try? NSRegularExpression(
                pattern: #"<span\b[^>]*ttm:role="x-roman"[^>]*>[\s\S]*?</span>"#,
                options: [.caseInsensitive]
            ) {
                let nsMain = mainInner as NSString
                mainInner = romaRegex.stringByReplacingMatches(
                    in: mainInner,
                    range: NSRange(location: 0, length: nsMain.length),
                    withTemplate: ""
                )
            }

            let text = normalizeNFKC(stripXMLTags(mainInner))
            if !text.isEmpty {
                lines.append(LyricLine(time: time, text: text, translation: translation))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    private func extractAttribute(_ name: String, from attrs: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"\b\#(name)="([^"]+)""#) else { return nil }
        let ns = attrs as NSString
        guard let match = regex.firstMatch(in: attrs, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private func parseTTMLTime(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("s") {
            return Double(trimmed.dropLast())
        }
        let parts = trimmed.split(separator: ":")
        if parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
            return h * 3600 + m * 60 + s
        } else if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) {
            return m * 60 + s
        } else if parts.count == 1, let s = Double(parts[0]) {
            return s
        }
        return nil
    }

    private func stripXMLTags(_ raw: String) -> String {
        let withoutTags = raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return withoutTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    // MARK: - LRCLIB

    private func fetchFromLRCLIB(track: Track) async -> LyricsData? {
        let title = cleanTitleForSearch(track.title)
        let artist = primaryArtist(track.artist)
        guard !title.isEmpty else { return nil }

        var components = URLComponents(string: "https://lrclib.net/api/search")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("YTMobileNext-iOS/1.1.7", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: request),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !array.isEmpty else {
            return nil
        }

        let best = array.first(where: { ($0["syncedLyrics"] as? String)?.isEmpty == false }) ?? array.first
        guard let best else { return nil }

        if let synced = best["syncedLyrics"] as? String, !synced.isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty {
                return LyricsData(
                    trackId: track.id,
                    lines: lines,
                    isSynced: true,
                    source: "LRCLIB",
                    plainText: best["plainLyrics"] as? String
                )
            }
        }
        if let plain = best["plainLyrics"] as? String, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = plain.components(separatedBy: .newlines)
                .map { normalizeNFKC($0) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { idx, text in LyricLine(id: "plain_\(idx)", time: 0, text: text) }
            if !lines.isEmpty {
                return LyricsData(
                    trackId: track.id,
                    lines: lines,
                    isSynced: false,
                    source: "LRCLIB",
                    plainText: plain
                )
            }
        }
        return nil
    }

    // MARK: - NetEase Cloud Music

    private func fetchFromNetEase(track: Track) async -> LyricsData? {
        let query = "\(cleanTitleForSearch(track.title)) \(primaryArtist(track.artist))".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        var searchComp = URLComponents(string: "https://music.163.com/api/search/get/web")
        searchComp?.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let searchURL = searchComp?.url else { return nil }

        var req = URLRequest(url: searchURL)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let (searchData, searchResp) = try? await session.data(for: req),
              let searchHTTP = searchResp as? HTTPURLResponse,
              (200...299).contains(searchHTTP.statusCode),
              let searchJSON = try? JSONSerialization.jsonObject(with: searchData) as? [String: Any],
              let result = searchJSON["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]],
              let firstSong = songs.first,
              let songId = firstSong["id"] as? Int else {
            return nil
        }

        guard let lyricURL = URL(string: "https://music.163.com/api/song/lyric?id=\(songId)&lv=1&tv=1") else {
            return nil
        }
        var lyricReq = URLRequest(url: lyricURL)
        lyricReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        lyricReq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let (lyricData, lyricResp) = try? await session.data(for: lyricReq),
              let lyricHTTP = lyricResp as? HTTPURLResponse,
              (200...299).contains(lyricHTTP.statusCode),
              let lyricJSON = try? JSONSerialization.jsonObject(with: lyricData) as? [String: Any] else {
            return nil
        }

        let mainLRC = (lyricJSON["lrc"] as? [String: Any])?["lyric"] as? String ?? ""
        let transLRC = (lyricJSON["tlyric"] as? [String: Any])?["lyric"] as? String ?? ""
        guard !mainLRC.isEmpty else { return nil }

        let mainLines = parseLRC(mainLRC)
        guard !mainLines.isEmpty else { return nil }
        let transLines = parseLRC(transLRC)

        let merged = mergeTranslations(main: mainLines, translations: transLines)
        return LyricsData(
            trackId: track.id,
            lines: merged,
            isSynced: true,
            source: "NetEase",
            plainText: merged.map(\.text).joined(separator: "\n")
        )
    }

    // MARK: - LRC Parsing

    private func parseLRC(_ raw: String) -> [LyricLine] {
        guard let regex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?\]"#) else {
            return []
        }
        var output: [LyricLine] = []
        raw.enumerateLines { line, _ in
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return }
            let textPart = regex.stringByReplacingMatches(
                in: line,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
            let cleaned = self.normalizeNFKC(textPart)
            guard !cleaned.isEmpty else { return }

            for match in matches {
                let minStr = ns.substring(with: match.range(at: 1))
                let secStr = ns.substring(with: match.range(at: 2))
                let fracStr = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : "0"
                guard let m = Double(minStr), let s = Double(secStr) else { continue }
                let frac: Double
                if fracStr.count == 1 {
                    frac = (Double(fracStr) ?? 0) / 10.0
                } else if fracStr.count == 2 {
                    frac = (Double(fracStr) ?? 0) / 100.0
                } else {
                    frac = (Double(fracStr) ?? 0) / 1000.0
                }
                let time = m * 60 + s + frac
                output.append(LyricLine(time: time, text: cleaned))
            }
        }
        return output.sorted { $0.time < $1.time }
    }

    private func mergeTranslations(main: [LyricLine], translations: [LyricLine]) -> [LyricLine] {
        guard !translations.isEmpty else { return main }
        return main.map { line in
            let matched = translations.min(by: { abs($0.time - line.time) < abs($1.time - line.time) })
            if let matched, abs(matched.time - line.time) <= 0.8 {
                return LyricLine(
                    id: line.id,
                    time: line.time,
                    text: line.text,
                    translation: matched.text,
                    isInterlude: line.isInterlude
                )
            }
            return line
        }
    }

    // MARK: - Post-Processing: NFKC, Credit Stripping, Translation Fallback, Interludes

    private func postProcessLyrics(_ data: LyricsData, track: Track, targetLanguage: AppLanguage) async -> LyricsData {
        // 1. Kangxi Radical + NFKC normalization & credit-header stripping
        var lines: [LyricLine] = data.lines.enumerated().compactMap { idx, line in
            let normText = normalizeNFKC(line.text)
            guard !normText.isEmpty else { return nil }
            if idx < 8 && isCreditHeaderLine(normText) {
                return nil
            }
            let normTrans = line.translation.map { normalizeNFKC($0) }.flatMap { $0.isEmpty ? nil : $0 }
            let normRomaji = line.romaji.map { normalizeNFKC($0) }.flatMap { $0.isEmpty ? nil : $0 }
            return LyricLine(
                id: line.id,
                time: line.time,
                text: normText,
                translation: normTrans,
                romaji: normRomaji,
                isInterlude: line.isInterlude
            )
        }

        // 2. Song-level Japanese lock & offline Romaji synthesis (CFStringTokenizer ja_JP + CFStringTransform)
        let isJapaneseSong = detectSongLevelJapanese(lines: lines, track: track)
        if isJapaneseSong {
            lines = lines.map { line in
                if line.isInterlude || (line.romaji?.isEmpty == false) {
                    return line
                }
                let romaji = Self.toOfflineJapaneseRomaji(line.text)
                return LyricLine(
                    id: line.id,
                    time: line.time,
                    text: line.text,
                    translation: line.translation,
                    romaji: romaji.isEmpty ? nil : romaji,
                    isInterlude: line.isInterlude
                )
            }
        }

        // 3. Multi-source translation fallback: Bing Edge Batch -> Google Translate fallback
        let hasTranslation = lines.contains { ($0.translation?.isEmpty == false) }
        if !hasTranslation && !lines.isEmpty && shouldAutoTranslate(lines) {
            let sourceTexts = lines.map(\.text)
            var translated = await batchTranslateEdge(sourceTexts, to: targetLanguage.translationTargetCode)
            if translated.count != lines.count {
                translated = await batchTranslateGoogle(sourceTexts, to: targetLanguage.googleTranslateCode)
            }
            if translated.count == lines.count {
                lines = zip(lines, translated).map { line, trans in
                    let normTrans = normalizeNFKC(trans)
                    let finalTrans = (normTrans.isEmpty || normTrans == line.text) ? nil : normTrans
                    return LyricLine(
                        id: line.id,
                        time: line.time,
                        text: line.text,
                        translation: finalTrans,
                        romaji: line.romaji,
                        isInterlude: line.isInterlude
                    )
                }
            }
        }

        // 4. Interlude synthesis (intro >= 8s, mid-song >= 14s)
        if data.isSynced && !lines.isEmpty {
            lines = synthesizeInterludes(lines)
        }

        return LyricsData(
            trackId: data.trackId,
            lines: lines,
            isSynced: data.isSynced,
            source: data.source,
            plainText: data.plainText
        )
    }

    // MARK: - Song-Level Japanese Lock & Offline Romaji

    private func detectSongLevelJapanese(lines: [LyricLine], track: Track) -> Bool {
        let headerSample = normalizeNFKC("\(track.title) \(track.artist)")
        if Self.containsKana(headerSample) {
            return true
        }
        var kanaLines = 0
        for line in lines where !line.isInterlude {
            if Self.containsKana(line.text) {
                kanaLines += 1
                if kanaLines >= 2 { return true }
            }
        }
        return kanaLines >= 1 && lines.count <= 4
    }

    private nonisolated static func containsKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3040...0x309F).contains(scalar.value) || (0x30A0...0x30FF).contains(scalar.value)
        }
    }

    /// Converts Japanese (Kana + Kanji) to Romaji completely offline using Japanese locale tokenizer
    /// so Kanji is read in Japanese (not Chinese Pinyin), after Kangxi Radical NFKC normalization.
    public nonisolated static func toOfflineJapaneseRomaji(_ raw: String) -> String {
        // Normalize Kangxi Radicals (U+2F00..U+2FDF) & compatibility forms via NFKC
        let normalized = raw.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "" }

        let hasJapaneseOrCJK = normalized.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
        }
        guard hasJapaneseOrCJK else { return "" }

        let cfText = normalized as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cfText))
        let jaLocale = Locale(identifier: "ja_JP") as CFLocale
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            range,
            kCFStringTokenizerUnitWord,
            jaLocale
        ) else {
            return ""
        }

        var parts: [String] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            if let attr = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
               !attr.isEmpty {
                let mutable = NSMutableString(string: attr) as CFMutableString
                CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
                let cleaned = (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    parts.append(cleaned)
                }
            } else {
                let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                if tokenRange.location != kCFNotFound, tokenRange.length > 0,
                   let sub = CFStringCreateWithSubstring(kCFAllocatorDefault, cfText, tokenRange) as String? {
                    let mutable = NSMutableString(string: sub) as CFMutableString
                    CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
                    CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
                    let cleaned = (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        parts.append(cleaned)
                    }
                }
            }
        }
        return parts.joined(separator: " ")
    }

    private func synthesizeInterludes(_ lines: [LyricLine]) -> [LyricLine] {
        var result: [LyricLine] = []
        if let first = lines.first, first.time >= 8.0 {
            result.append(LyricLine(id: "interlude_intro", time: 0.0, text: "♪ ♪ ♪", isInterlude: true))
        }
        for i in 0..<lines.count {
            let current = lines[i]
            result.append(current)
            if i + 1 < lines.count {
                let next = lines[i + 1]
                let gap = next.time - current.time
                if gap >= 14.0 {
                    let interludeTime = current.time + min(3.0, gap * 0.25)
                    result.append(LyricLine(
                        id: "interlude_\(i)",
                        time: interludeTime,
                        text: "♪ ♪ ♪",
                        isInterlude: true
                    ))
                }
            }
        }
        return result
    }

    private func isCreditHeaderLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        let patterns = [
            #"^(?:作词|作詞|作曲|编曲|編曲|制作人|製作人|混音|母带|母帶|监制|監製|录音|錄音|出品|发行|發行|词|詞|曲|演唱|歌手)\s*[:：/]"#,
            #"^(?:lyrics|music|composed|arranged|produced|mixed|mastered|written)\s*(?:by)?\s*[:：]"#
        ]
        for pattern in patterns {
            if lower.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    private func shouldAutoTranslate(_ lines: [LyricLine]) -> Bool {
        let sample = lines.prefix(12).map(\.text).joined()
        guard !sample.isEmpty else { return false }
        var cjkCount = 0
        var totalLetters = 0
        for scalar in sample.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                totalLetters += 1
                if (0x4E00...0x9FFF).contains(scalar.value) {
                    cjkCount += 1
                }
            }
        }
        guard totalLetters > 0 else { return false }
        let cjkRatio = Double(cjkCount) / Double(totalLetters)
        // Skip if already predominantly Chinese (and no Japanese Kana)
        let hasKana = sample.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
        return hasKana || cjkRatio < 0.35
    }

    // MARK: - Bing / Edge Batch Translation

    private func fetchEdgeAuthToken() async -> String? {
        if let cached = edgeToken, Date() < cached.expiresAt {
            return cached.token
        }
        guard let url = URL(string: "https://edge.microsoft.com/translate/auth") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return nil
        }
        edgeToken = (token, Date().addingTimeInterval(8 * 60))
        return token
    }

    private func batchTranslateEdge(_ texts: [String], to targetCode: String) async -> [String] {
        guard let token = await fetchEdgeAuthToken() else { return [] }
        guard let url = URL(string: "https://api-edge.cognitive.microsofttranslator.com/translate?from=&to=\(targetCode)&api-version=3.0") else {
            return []
        }
        var results: [String] = []
        let chunkSize = 40
        var index = 0
        while index < texts.count {
            let end = min(index + chunkSize, texts.count)
            let chunk = Array(texts[index..<end])
            let body = chunk.map { ["Text": $0] }
            guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return [] }

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData

            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return []
            }
            for item in array {
                let translations = item["translations"] as? [[String: Any]]
                let text = (translations?.first?["text"] as? String) ?? ""
                results.append(text)
            }
            index = end
        }
        return results
    }

    // MARK: - Google Translate Fallback

    private func batchTranslateGoogle(_ texts: [String], to targetCode: String) async -> [String] {
        guard !texts.isEmpty else { return [] }
        var results: [String] = []
        let chunkSize = 20
        var index = 0
        while index < texts.count {
            let end = min(index + chunkSize, texts.count)
            let chunk = Array(texts[index..<end])
            let joined = chunk.joined(separator: "\n")
            var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
            comps?.queryItems = [
                URLQueryItem(name: "client", value: "gtx"),
                URLQueryItem(name: "sl", value: "auto"),
                URLQueryItem(name: "tl", value: targetCode),
                URLQueryItem(name: "dt", value: "t"),
                URLQueryItem(name: "q", value: joined)
            ]
            guard let url = comps?.url else { return [] }
            var req = URLRequest(url: url)
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let segments = root.first as? [[Any]] else {
                return []
            }
            let combined = segments.compactMap { $0.first as? String }.joined()
            let splitLines = combined.components(separatedBy: .newlines)
            if splitLines.count == chunk.count {
                results.append(contentsOf: splitLines)
            } else {
                for i in 0..<chunk.count {
                    results.append(i < splitLines.count ? splitLines[i] : "")
                }
            }
            index = end
        }
        return results
    }

    // MARK: - String Normalization Helpers

    private nonisolated func normalizeNFKC(_ input: String) -> String {
        input.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cleanTitleForSearch(_ title: String) -> String {
        let nfkc = normalizeNFKC(title)
        let stripped = nfkc.replacingOccurrences(
            of: #"\s*[\(\[（【](?:official|mv|music video|lyric|audio|live|hd|4k|feat\.|ft\.)[^)\]\）】]*[\)\]）】]"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func primaryArtist(_ artist: String) -> String {
        let parts = artist.components(separatedBy: CharacterSet(charactersIn: "•·,&、"))
        return normalizeNFKC(parts.first ?? artist)
    }

    private func normalizeMatchKey(_ input: String) -> String {
        Self.normalizeMatchKeyStatic(input)
    }

    private static func normalizeMatchKeyStatic(_ input: String) -> String {
        let nfkc = input.precomposedStringWithCompatibilityMapping.lowercased()
        let allowed = nfkc.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(allowed))
    }
}
