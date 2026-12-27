import Foundation
import SwiftUI
import UniformTypeIdentifiers

public struct LocalPlaylist: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String
    public var tracks: [Track]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        tracks: [Track] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.tracks = tracks
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ListeningRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let trackId: String
    public let title: String
    public let artist: String
    public let artwork: String
    public let playedAt: Date
    public let durationSeconds: Double

    public init(
        id: String = UUID().uuidString,
        trackId: String,
        title: String,
        artist: String,
        artwork: String = "",
        playedAt: Date = Date(),
        durationSeconds: Double = 180
    ) {
        self.id = id
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.artwork = artwork
        self.playedAt = playedAt
        self.durationSeconds = durationSeconds
    }
}

public enum ProxyType: String, Codable, CaseIterable, Identifiable, Sendable {
    case http
    case socks5

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .http: return "HTTP / HTTPS"
        case .socks5: return "SOCKS5"
        }
    }
}

public struct ProxyConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var type: ProxyType
    public var host: String
    public var port: Int

    public init(enabled: Bool = false, type: ProxyType = .http, host: String = "", port: Int = 7890) {
        self.enabled = enabled
        self.type = type
        self.host = host
        self.port = port
    }

    public var isValid: Bool {
        enabled && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && port > 0 && port <= 65535
    }
}

public struct AppBackupSettings: Codable, Sendable {
    public var theme: ThemeStyle
    public var language: AppLanguage
    public var showTranslation: Bool
    public var showRomaji: Bool
    public var playbackSpeed: Double
    public var loudnessNormalization: Bool
    public var musicHapticsEnabled: Bool
    public var smartDownloadsEnabled: Bool
    public var smartDownloadsCap: Int
    public var proxy: ProxyConfig
    public var alarm: PlaybackAlarmConfig

    public init(
        theme: ThemeStyle = .defaultDark,
        language: AppLanguage = .zhHans,
        showTranslation: Bool = true,
        showRomaji: Bool = false,
        playbackSpeed: Double = 1.0,
        loudnessNormalization: Bool = false,
        musicHapticsEnabled: Bool = false,
        smartDownloadsEnabled: Bool = false,
        smartDownloadsCap: Int = 100,
        proxy: ProxyConfig = ProxyConfig(),
        alarm: PlaybackAlarmConfig = PlaybackAlarmConfig()
    ) {
        self.theme = theme
        self.language = language
        self.showTranslation = showTranslation
        self.showRomaji = showRomaji
        self.playbackSpeed = playbackSpeed
        self.loudnessNormalization = loudnessNormalization
        self.musicHapticsEnabled = musicHapticsEnabled
        self.smartDownloadsEnabled = smartDownloadsEnabled
        self.smartDownloadsCap = smartDownloadsCap
        self.proxy = proxy
        self.alarm = alarm
    }
}

public struct AppBackupPayload: Codable, Sendable {
    public var version: Int
    public var exportedAt: Date
    public var localPlaylists: [LocalPlaylist]
    public var favorites: [Track]
    public var recents: [Track]
    public var listeningHistory: [ListeningRecord]
    public var eqState: EQState
    public var settings: AppBackupSettings

    public init(
        version: Int = 1,
        exportedAt: Date = Date(),
        localPlaylists: [LocalPlaylist] = [],
        favorites: [Track] = [],
        recents: [Track] = [],
        listeningHistory: [ListeningRecord] = [],
        eqState: EQState = EQState(),
        settings: AppBackupSettings = AppBackupSettings()
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.localPlaylists = localPlaylists
        self.favorites = favorites
        self.recents = recents
        self.listeningHistory = listeningHistory
        self.eqState = eqState
        self.settings = settings
    }
}

public struct AppBackupDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json] }

    public var data: Data

    public init(payload: AppBackupPayload) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.data = (try? encoder.encode(payload)) ?? Data("{}".utf8)
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
