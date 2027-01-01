import AVFoundation
import Combine
import CoreHaptics
import Foundation
import UserNotifications

// MARK: - 10-Band EQ & AutoEQ Presets

public enum EQPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case flat
    case airPodsPro2
    case airPodsMax
    case sonyWH1000XM5
    case sennheiserHD600
    case moondropBlessing3
    case acg
    case vocal
    case bassBoost
    case live
    case lateNight
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flat: return "Flat (原声)"
        case .airPodsPro2: return "AirPods Pro 2 (AutoEQ)"
        case .airPodsMax: return "AirPods Max (AutoEQ)"
        case .sonyWH1000XM5: return "Sony WH-1000XM5 (AutoEQ)"
        case .sennheiserHD600: return "Sennheiser HD 600 (AutoEQ)"
        case .moondropBlessing3: return "Moondrop Blessing 3 (AutoEQ)"
        case .acg: return "ACG / 动漫"
        case .vocal: return "人声增强"
        case .bassBoost: return "低音增强"
        case .live: return "现场 Live"
        case .lateNight: return "深夜轻听"
        case .custom: return "自定义"
        }
    }

    /// 10-band gains in dB for [31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k] Hz
    public var defaultBands: [Double] {
        switch self {
        case .flat:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .airPodsPro2:
            return [1.2, 0.8, -0.6, -1.4, -0.4, 0.6, 1.5, 1.8, 0.9, 1.4]
        case .airPodsMax:
            return [0.5, 0.4, -0.5, -1.2, -0.2, 0.8, 2.2, 3.1, 1.6, 1.0]
        case .sonyWH1000XM5:
            return [-3.5, -4.2, -3.0, -1.5, 0.5, 1.4, 2.6, 3.0, 2.2, 1.8]
        case .sennheiserHD600:
            return [4.2, 2.8, 1.0, -0.6, -0.4, 0.2, 0.6, -0.8, 0.5, 1.2]
        case .moondropBlessing3:
            return [1.8, 1.2, 0.4, -0.4, 0.0, 0.4, -0.6, -0.9, 0.8, 1.5]
        case .acg:
            return [2.0, 1.5, 0.0, -1.0, 0.5, 2.0, 3.2, 3.5, 2.8, 2.2]
        case .vocal:
            return [-1.5, -1.0, -0.5, 0.5, 2.0, 3.5, 3.0, 1.8, 0.5, 0.0]
        case .bassBoost:
            return [6.0, 5.2, 3.8, 1.5, 0.0, -0.5, 0.0, 0.5, 1.0, 0.5]
        case .live:
            return [2.5, 1.8, 0.5, -0.8, -0.5, 1.2, 2.5, 3.2, 3.5, 2.8]
        case .lateNight:
            return [-2.0, -1.5, 0.0, 1.2, 2.0, 2.2, 1.5, 0.5, -1.5, -2.5]
        case .custom:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        }
    }
}

public struct EQState: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var preset: EQPreset
    public var bands: [Double]

    public static let frequencies: [String] = [
        "31Hz", "62Hz", "125Hz", "250Hz", "500Hz", "1kHz", "2kHz", "4kHz", "8kHz", "16kHz"
    ]

    public static let frequencyValues: [Float] = [
        31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000
    ]

    public init(enabled: Bool = false, preset: EQPreset = .flat, bands: [Double] = EQPreset.flat.defaultBands) {
        self.enabled = enabled
        self.preset = preset
        self.bands = bands.count == 10 ? bands : EQPreset.flat.defaultBands
    }
}

public enum SleepTimerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case minutes15
    case minutes30
    case minutes60
    case endOfTrack

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .minutes15: return "15 分钟"
        case .minutes30: return "30 分钟"
        case .minutes60: return "60 分钟"
        case .endOfTrack: return "播完当前歌曲"
        }
    }

    public var durationSeconds: TimeInterval? {
        switch self {
        case .off, .endOfTrack: return nil
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .minutes60: return 60 * 60
        }
    }
}

public struct PlaybackAlarmConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hour: Int
    public var minute: Int
    public var repeatDaily: Bool
    public var label: String

    public init(
        enabled: Bool = false,
        hour: Int = 7,
        minute: Int = 30,
        repeatDaily: Bool = true,
        label: String = "YTM 定时播放"
    ) {
        self.enabled = enabled
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
        self.repeatDaily = repeatDaily
        self.label = label
    }

    public var formattedTime: String {
        String(format: "%02d:%02d", hour, minute)
    }
}

// MARK: - One-Tap Vibe Presets

public enum VibePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal
    case slowedReverb
    case nightcore

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .normal: return "vibe.normal"
        case .slowedReverb: return "vibe.slowed_reverb"
        case .nightcore: return "vibe.nightcore"
        }
    }

    public var iconName: String {
        switch self {
        case .normal: return "waveform"
        case .slowedReverb: return "moon.haze.fill"
        case .nightcore: return "bolt.fill"
        }
    }

    public var speed: Double {
        switch self {
        case .normal: return 1.0
        case .slowedReverb: return 0.85
        case .nightcore: return 1.22
        }
    }

    /// 10-band EQ contour tailored for each vibe preset.
    public var eqBands: [Double] {
        switch self {
        case .normal:
            return EQPreset.flat.defaultBands
        case .slowedReverb:
            // Warm bass/mid contour + subtle ambient roll-off
            return [4.2, 3.6, 2.8, 1.8, 1.0, 0.2, -0.8, -1.6, -2.2, -2.6]
        case .nightcore:
            // Crisp bright upper-mid & treble contour
            return [1.2, 0.8, 0.0, -0.6, 0.8, 2.2, 3.4, 4.0, 3.6, 3.0]
        }
    }

    public var ambientBoostMultiplier: Float {
        switch self {
        case .normal: return 1.0
        case .slowedReverb: return 1.06
        case .nightcore: return 1.02
        }
    }
}

// MARK: - AudioEffectsManager

@MainActor
public final class AudioEffectsManager: ObservableObject {
    private static let eqDefaultsKey = "ytm_mobile_next_eq_state"
    private static let speedDefaultsKey = "ytm_mobile_next_playback_speed"
    private static let normDefaultsKey = "ytm_mobile_next_loudness_norm"
    private static let hapticsDefaultsKey = "ytm_mobile_next_music_haptics"
    private static let alarmDefaultsKey = "ytm_mobile_next_playback_alarm"
    private static let vibeDefaultsKey = "ytm_mobile_next_vibe_preset"
    private static let alarmNotificationId = "app.ytmdesk.ios.playback_alarm"

    @Published public private(set) var activeVibe: VibePreset = .normal {
        didSet {
            UserDefaults.standard.set(activeVibe.rawValue, forKey: Self.vibeDefaultsKey)
        }
    }

    @Published public var eqState: EQState = EQState() {
        didSet { persistEQ() }
    }
    @Published public var playbackSpeed: Double = 1.0 {
        didSet {
            let clamped = max(0.5, min(2.0, playbackSpeed))
            if clamped != playbackSpeed { playbackSpeed = clamped; return }
            UserDefaults.standard.set(playbackSpeed, forKey: Self.speedDefaultsKey)
            onAudioSettingsChanged?()
        }
    }
    @Published public var loudnessNormalization: Bool = false {
        didSet {
            UserDefaults.standard.set(loudnessNormalization, forKey: Self.normDefaultsKey)
            onAudioSettingsChanged?()
        }
    }
    @Published public var musicHapticsEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(musicHapticsEnabled, forKey: Self.hapticsDefaultsKey)
            if !musicHapticsEnabled {
                stopHapticsLoop()
            }
        }
    }

    // Sleep Timer
    @Published public private(set) var sleepTimerMode: SleepTimerMode = .off
    @Published public private(set) var sleepTimerRemaining: TimeInterval = 0

    // Scheduled Alarm
    @Published public var alarmConfig: PlaybackAlarmConfig = PlaybackAlarmConfig() {
        didSet { persistAlarm() }
    }

    public var onSleepTimerFired: (@MainActor () -> Void)?
    public var onAlarmTriggered: (@MainActor () -> Void)?
    public var onAudioSettingsChanged: (@MainActor () -> Void)?

    private var sleepTimerTask: Task<Void, Never>?
    private var alarmCheckTask: Task<Void, Never>?
    private var lastAlarmTriggerMinuteKey: String = ""

    // CoreHaptics
    private var hapticEngine: CHHapticEngine?
    private var hapticsTask: Task<Void, Never>?
    private var isPlaybackActive: Bool = false

    public init() {
        loadPersistedState()
        startAlarmMonitor()
    }

    private func loadPersistedState() {
        if let data = UserDefaults.standard.data(forKey: Self.eqDefaultsKey),
           let decoded = try? JSONDecoder().decode(EQState.self, from: data) {
            self.eqState = decoded
        }
        let savedSpeed = UserDefaults.standard.double(forKey: Self.speedDefaultsKey)
        if savedSpeed >= 0.5 && savedSpeed <= 2.0 {
            self.playbackSpeed = savedSpeed
        }
        self.loudnessNormalization = UserDefaults.standard.bool(forKey: Self.normDefaultsKey)
        self.musicHapticsEnabled = UserDefaults.standard.bool(forKey: Self.hapticsDefaultsKey)
        if let alarmData = UserDefaults.standard.data(forKey: Self.alarmDefaultsKey),
           let decodedAlarm = try? JSONDecoder().decode(PlaybackAlarmConfig.self, from: alarmData) {
            self.alarmConfig = decodedAlarm
        }
        if let savedVibe = UserDefaults.standard.string(forKey: Self.vibeDefaultsKey),
           let vibe = VibePreset(rawValue: savedVibe) {
            self.activeVibe = vibe
        }
    }

    private func persistEQ() {
        if let data = try? JSONEncoder().encode(eqState) {
            UserDefaults.standard.set(data, forKey: Self.eqDefaultsKey)
        }
        onAudioSettingsChanged?()
    }

    private func persistAlarm() {
        if let data = try? JSONEncoder().encode(alarmConfig) {
            UserDefaults.standard.set(data, forKey: Self.alarmDefaultsKey)
        }
    }

    // MARK: - EQ Helpers

    public func selectPreset(_ preset: EQPreset) {
        eqState.preset = preset
        if preset != .custom {
            eqState.bands = preset.defaultBands
        }
        if preset != .flat {
            eqState.enabled = true
        }
    }

    public func updateBand(index: Int, gain: Double) {
        guard eqState.bands.indices.contains(index) else { return }
        let clamped = max(-12.0, min(12.0, gain))
        eqState.bands[index] = clamped
        eqState.preset = .custom
        eqState.enabled = true
    }

    public func resetEQ() {
        eqState = EQState(enabled: false, preset: .flat, bands: EQPreset.flat.defaultBands)
        if activeVibe != .normal {
            activeVibe = .normal
        }
    }

    public func applyVibePreset(_ vibe: VibePreset) {
        activeVibe = vibe
        playbackSpeed = vibe.speed
        switch vibe {
        case .normal:
            eqState = EQState(enabled: false, preset: .flat, bands: EQPreset.flat.defaultBands)
        case .slowedReverb, .nightcore:
            eqState = EQState(enabled: true, preset: .custom, bands: vibe.eqBands)
        }
        onAudioSettingsChanged?()
    }

    /// Computes effective output volume multiplier accounting for loudness normalization, vibe contour & EQ headroom.
    public var effectiveVolumeMultiplier: Float {
        var gain: Float = loudnessNormalization ? 0.85 : 1.0
        gain = min(1.0, gain * activeVibe.ambientBoostMultiplier)
        if eqState.enabled {
            let maxBoost = eqState.bands.max() ?? 0
            if maxBoost > 2.0 {
                // Soft headroom attenuation to prevent clipping
                let reduction = Float(min(0.28, (maxBoost - 2.0) * 0.025))
                gain = max(0.55, gain - reduction)
            }
        }
        return gain
    }

    // MARK: - Sleep Timer

    public func setSleepTimer(_ mode: SleepTimerMode) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerMode = mode

        guard let totalSeconds = mode.durationSeconds else {
            sleepTimerRemaining = 0
            return
        }

        sleepTimerRemaining = totalSeconds
        let endDate = Date().addingTimeInterval(totalSeconds)
        sleepTimerTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let remaining = endDate.timeIntervalSinceNow
                if remaining <= 0 {
                    self.sleepTimerRemaining = 0
                    self.sleepTimerMode = .off
                    self.onSleepTimerFired?()
                    return
                }
                self.sleepTimerRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    public func consumeEndOfTrackSleepTimerIfNeeded() -> Bool {
        if sleepTimerMode == .endOfTrack {
            sleepTimerMode = .off
            sleepTimerRemaining = 0
            return true
        }
        return false
    }

    // MARK: - Scheduled Playback Alarm

    public func applyAlarmSchedule(_ config: PlaybackAlarmConfig) async {
        alarmConfig = config
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.alarmNotificationId])

        guard config.enabled else { return }

        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }

        let content = UNMutableNotificationContent()
        content.title = config.label.isEmpty ? "YTM 定时播放" : config.label
        content.body = "定时播放闹钟已触发，点击打开继续收听音乐。"
        content.sound = .default

        var dateComponents = DateComponents()
        dateComponents.hour = config.hour
        dateComponents.minute = config.minute

        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: config.repeatDaily)
        let request = UNNotificationRequest(identifier: Self.alarmNotificationId, content: content, trigger: trigger)
        try? await center.add(request)
    }

    private func startAlarmMonitor() {
        alarmCheckTask?.cancel()
        alarmCheckTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                if self.alarmConfig.enabled {
                    let now = Date()
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: now)
                    if comps.hour == self.alarmConfig.hour && comps.minute == self.alarmConfig.minute {
                        let key = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)-\(comps.hour ?? 0)-\(comps.minute ?? 0)"
                        if key != self.lastAlarmTriggerMinuteKey {
                            self.lastAlarmTriggerMinuteKey = key
                            self.onAlarmTriggered?()
                            if !self.alarmConfig.repeatDaily {
                                self.alarmConfig.enabled = false
                            }
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    // MARK: - Music Haptics (CoreHaptics)

    public var supportsHaptics: Bool {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    public func updatePlaybackStateForHaptics(isPlaying: Bool) {
        isPlaybackActive = isPlaying
        if isPlaying && musicHapticsEnabled {
            startHapticsLoop()
        } else {
            stopHapticsLoop()
        }
    }

    private func ensureHapticEngine() {
        guard supportsHaptics else { return }
        if hapticEngine == nil {
            do {
                let engine = try CHHapticEngine()
                engine.resetHandler = { [weak self] in
                    Task { @MainActor [weak self] in
                        try? self?.hapticEngine?.start()
                    }
                }
                try engine.start()
                hapticEngine = engine
            } catch {
                hapticEngine = nil
            }
        } else {
            try? hapticEngine?.start()
        }
    }

    private func startHapticsLoop() {
        guard supportsHaptics, musicHapticsEnabled, isPlaybackActive else { return }
        guard hapticsTask == nil else { return }
        ensureHapticEngine()

        hapticsTask = Task { @MainActor [weak self] in
            var step = 0
            while let self, !Task.isCancelled, self.musicHapticsEnabled, self.isPlaybackActive {
                self.playSubtleBeatPulse(accent: step % 4 == 0)
                step += 1
                // Subtle rhythmic cadence scaled by playback speed (~110 BPM base)
                let baseInterval = 0.545 / max(0.5, self.playbackSpeed)
                let ns = UInt64(max(0.22, baseInterval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
            }
            self?.hapticsTask = nil
        }
    }

    private func stopHapticsLoop() {
        hapticsTask?.cancel()
        hapticsTask = nil
    }

    private func playSubtleBeatPulse(accent: Bool) {
        guard let engine = hapticEngine else { return }
        let intensityValue: Float = accent ? 0.36 : 0.18
        let sharpnessValue: Float = accent ? 0.42 : 0.25
        let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: intensityValue)
        let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpnessValue)
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [intensity, sharpness],
            relativeTime: 0
        )
        if let pattern = try? CHHapticPattern(events: [event], parameters: []),
           let player = try? engine.makePlayer(with: pattern) {
            try? player.start(atTime: CHHapticTimeImmediate)
        }
    }
}
