import Foundation

/// Fetches YouTube playback heatmap ("Most Replayed" / `heatMarkerRenderer`) data
/// to locate the chorus / climax ("Best Part") of a track, with per-video caching.
public actor TrackHighlightsService {
    private var cache: [String: Double] = [:]
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: config)
        }
    }

    /// Returns cached best-part timestamp in seconds if available.
    public func cachedBestPart(for videoId: String) -> Double? {
        cache[videoId]
    }

    /// Fetches the peak `heatMarkerRenderer` timestamp in seconds from YouTube InnerTube `/youtubei/v1/next`.
    /// Returns `nil` when no heatmap data is present (caller may fall back to `duration * 0.32`).
    public func fetchBestPartSeconds(videoId: String) async -> Double? {
        guard !videoId.isEmpty else { return nil }
        if let cached = cache[videoId] {
            return cached
        }

        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false") else {
            return nil
        }

        let payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20250101.00.00",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "videoId": videoId
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/watch?v=\(videoId)", forHTTPHeaderField: "Referer")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if let peak = Self.extractPeakHeatMarkerSeconds(from: root) {
                cache[videoId] = peak
                return peak
            }
        } catch {
            return nil
        }

        return nil
    }

    /// Fallback calculation when heatmap data is unavailable: 32% of track duration.
    public static func fallbackBestPartSeconds(duration: Double?) -> Double {
        let baseDuration = (duration ?? 180) > 10 ? (duration ?? 180) : 180
        return max(10, baseDuration * 0.32)
    }

    private struct HeatMarker {
        let startSeconds: Double
        let intensity: Double
    }

    private static func extractPeakHeatMarkerSeconds(from root: Any) -> Double? {
        var markers: [HeatMarker] = []
        collectHeatMarkers(in: root, into: &markers)
        guard !markers.isEmpty else { return nil }

        // Prefer peaks after the first 8 seconds to skip opening intro spikes
        let nonIntro = markers.filter { $0.startSeconds >= 8.0 }
        let pool = nonIntro.isEmpty ? markers : nonIntro

        guard let best = pool.max(by: { lhs, rhs in
            if lhs.intensity == rhs.intensity {
                return lhs.startSeconds > rhs.startSeconds
            }
            return lhs.intensity < rhs.intensity
        }) else {
            return nil
        }
        return best.startSeconds
    }

    private static func collectHeatMarkers(in node: Any, into markers: inout [HeatMarker]) {
        if let dict = node as? [String: Any] {
            if let renderer = dict["heatMarkerRenderer"] as? [String: Any],
               let startMs = parseDouble(renderer["timeRangeStartMillis"]),
               let intensity = parseDouble(renderer["heatMarkerIntensityScoreNormalized"]) {
                markers.append(HeatMarker(startSeconds: startMs / 1000.0, intensity: intensity))
            }
            for (_, value) in dict {
                collectHeatMarkers(in: value, into: &markers)
            }
        } else if let array = node as? [Any] {
            for item in array {
                collectHeatMarkers(in: item, into: &markers)
            }
        }
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        if let num = raw as? Double { return num }
        if let num = raw as? Int { return Double(num) }
        if let num = raw as? NSNumber { return num.doubleValue }
        if let str = raw as? String { return Double(str) }
        return nil
    }
}
