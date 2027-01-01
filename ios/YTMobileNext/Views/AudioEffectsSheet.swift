import SwiftUI

struct AudioEffectsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @ObservedObject var effects: AudioEffectsManager

    @State private var alarmTime: Date = Date()
    @State private var alarmEnabled: Bool = false
    @State private var alarmRepeatDaily: Bool = true

    private let quickSpeeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        let palette = store.theme.palette

        NavigationStack {
            List {
                vibePresetsSection(palette: palette)
                eqSection(palette: palette)
                playbackEffectsSection(palette: palette)
                sleepTimerSection(palette: palette)
                alarmSection(palette: palette)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("音效、均衡器与定时")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                alarmEnabled = effects.alarmConfig.enabled
                alarmRepeatDaily = effects.alarmConfig.repeatDaily
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                comps.hour = effects.alarmConfig.hour
                comps.minute = effects.alarmConfig.minute
                if let date = Calendar.current.date(from: comps) {
                    alarmTime = date
                }
            }
        }
    }

    private func vibePresetsSection(palette: ThemePalette) -> some View {
        Section(store.t("vibe.section_title")) {
            HStack(spacing: 10) {
                ForEach(VibePreset.allCases) { vibe in
                    let isSelected = effects.activeVibe == vibe
                    Button {
                        effects.applyVibePreset(vibe)
                        store.showToast("\(store.t("vibe.applied")): \(store.t(vibe.localizationKey))")
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: vibe.iconName)
                                .font(.system(size: 18, weight: .semibold))
                            Text(store.t(vibe.localizationKey))
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(String(format: "%.2gx", vibe.speed))
                                .font(.caption2.monospacedDigit())
                                .opacity(0.8)
                        }
                        .foregroundStyle(isSelected ? palette.onPrimary : palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isSelected ? palette.primary : palette.surfaceVariant)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? palette.primary : palette.outline.opacity(0.45), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(palette.surface)
    }

    private func eqSection(palette: ThemePalette) -> some View {
        Section("10 段均衡器 & AutoEQ 耳机预设") {
            Toggle(isOn: $effects.eqState.enabled) {
                Label("启用 10 段均衡器", systemImage: "slider.horizontal.3")
                    .foregroundStyle(palette.textPrimary)
            }

            Picker("耳机 / 风格预设", selection: Binding(
                get: { effects.eqState.preset },
                set: { effects.selectPreset($0) }
            )) {
                ForEach(EQPreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }
            .foregroundStyle(palette.textPrimary)

            VStack(spacing: 10) {
                ForEach(0..<10, id: \.self) { idx in
                    HStack(spacing: 10) {
                        Text(EQState.frequencies[idx])
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 42, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { effects.eqState.bands.indices.contains(idx) ? effects.eqState.bands[idx] : 0 },
                                set: { effects.updateBand(index: idx, gain: $0) }
                            ),
                            in: -12...12,
                            step: 0.5
                        )
                        .tint(palette.primary)

                        Text(String(format: "%+.1f dB", effects.eqState.bands.indices.contains(idx) ? effects.eqState.bands[idx] : 0))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 54, alignment: .trailing)
                    }
                }
            }
            .padding(.vertical, 4)

            Button {
                effects.resetEQ()
                store.showToast("已重置均衡器为 Flat")
            } label: {
                Label("重置为 Flat (0 dB)", systemImage: "arrow.counterclockwise")
                    .foregroundStyle(palette.primary)
            }
        }
        .listRowBackground(palette.surface)
    }

    private func playbackEffectsSection(palette: ThemePalette) -> some View {
        Section("倍速、响度均衡与音乐触感") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("播放速度", systemImage: "speedometer")
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(String(format: "%.2fx", effects.playbackSpeed))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.primary)
                }

                Slider(value: $effects.playbackSpeed, in: 0.5...2.0, step: 0.05)
                    .tint(palette.primary)

                HStack(spacing: 8) {
                    ForEach(quickSpeeds, id: \.self) { spd in
                        let selected = abs(effects.playbackSpeed - spd) < 0.01
                        Button {
                            effects.playbackSpeed = spd
                        } label: {
                            Text(String(format: "%.2gx", spd))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? palette.onPrimary : palette.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(selected ? palette.primary : palette.surfaceVariant)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 4)

            Toggle(isOn: $effects.loudnessNormalization) {
                Label("响度均衡（音量平滑）", systemImage: "waveform.path.ecg")
                    .foregroundStyle(palette.textPrimary)
            }

            Toggle(isOn: $effects.musicHapticsEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("音乐触感反馈 (CoreHaptics)", systemImage: "iphone.radiowaves.left.and.right")
                        .foregroundStyle(palette.textPrimary)
                    Text(effects.supportsHaptics ? "随音乐节拍提供细腻震动触感" : "当前设备不支持触感引擎")
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary)
                }
            }
            .disabled(!effects.supportsHaptics)
        }
        .listRowBackground(palette.surface)
    }

    private func sleepTimerSection(palette: ThemePalette) -> some View {
        Section("睡眠定时器") {
            ForEach(SleepTimerMode.allCases) { mode in
                let isSelected = effects.sleepTimerMode == mode
                Button {
                    effects.setSleepTimer(mode)
                    store.showToast(mode == .off ? "已关闭睡眠定时" : "睡眠定时：\(mode.displayName)")
                } label: {
                    HStack {
                        Label(mode.displayName, systemImage: mode == .off ? "moon" : "moon.zzz.fill")
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        if isSelected && effects.sleepTimerRemaining > 0 {
                            Text(Formatters.duration(effects.sleepTimerRemaining))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.primary)
                        }
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(palette.primary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .listRowBackground(palette.surface)
    }

    private func alarmSection(palette: ThemePalette) -> some View {
        Section("定时播放闹钟") {
            Toggle(isOn: $alarmEnabled) {
                Label("开启定时播放闹钟", systemImage: "alarm.fill")
                    .foregroundStyle(palette.textPrimary)
            }

            DatePicker("触发时间", selection: $alarmTime, displayedComponents: .hourAndMinute)
                .foregroundStyle(palette.textPrimary)

            Toggle(isOn: $alarmRepeatDaily) {
                Label("每天重复", systemImage: "repeat")
                    .foregroundStyle(palette.textPrimary)
            }

            Button {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: alarmTime)
                let cfg = PlaybackAlarmConfig(
                    enabled: alarmEnabled,
                    hour: comps.hour ?? 7,
                    minute: comps.minute ?? 30,
                    repeatDaily: alarmRepeatDaily
                )
                Task {
                    await effects.applyAlarmSchedule(cfg)
                    store.showToast(cfg.enabled ? "已保存定时闹钟 \(cfg.formattedTime)" : "已关闭定时播放闹钟")
                }
            } label: {
                Label("保存闹钟设置", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(palette.primary)
            }
        }
        .listRowBackground(palette.surface)
    }
}
