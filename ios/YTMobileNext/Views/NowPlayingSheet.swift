import AVKit
import Combine
import SwiftUI
import UIKit

struct NowPlayingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    private enum DisplayMode: String, CaseIterable, Identifiable {
        case cover = "封面"
        case vinyl = "黑胶"
        case lyrics = "歌词"

        var id: String { rawValue }
    }

    @State private var displayMode: DisplayMode = .cover
    @State private var isScrubbing = false
    @State private var scrubPosition: TimeInterval = 0
    @State private var vinylAngle: Double = 0
    @State private var showAudioEffects = false
    @State private var showLyricSources = false
    @State private var showLyricTiming = false
    @State private var showLyricPoster = false
    @State private var coverDragOffset: CGFloat = 0
    @State private var seekIndicator: (symbol: String, text: String)? = nil
    @State private var seekIndicatorTask: Task<Void, Never>?

    private let vinylTimer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    private var track: Track? {
        store.currentTrack
    }

    private var effectiveDuration: TimeInterval {
        if store.duration > 0 { return store.duration }
        if let dur = track?.durationSeconds, dur > 0 { return dur }
        return 1
    }

    private var displayedPosition: TimeInterval {
        isScrubbing ? scrubPosition : store.position
    }

    private var activeLyricIndex: Int? {
        guard let lyrics = store.lyrics, lyrics.isSynced, !lyrics.lines.isEmpty else { return nil }
        let pos = displayedPosition + 0.15
        let override = store.currentTimingOverride
        var matched: Int?
        for (idx, line) in lyrics.lines.enumerated() {
            if override.effectiveTime(for: line) <= pos {
                matched = idx
            } else {
                break
            }
        }
        return matched
    }

    var body: some View {
        let palette = store.theme.palette

        ZStack {
            ambientBackdrop(palette: palette)

            VStack(spacing: 16) {
                topBar(palette: palette)

                if let track {
                    mainStage(track: track, palette: palette)
                        .frame(maxHeight: .infinity)

                    glassFeaturePillsRow(palette: palette)

                    trackInfoAndActions(track: track, palette: palette)

                    scrubberSection(palette: palette)

                    transportControls(palette: palette)

                    bottomUtilityBar(palette: palette)
                } else {
                    Spacer()
                    Text("当前没有正在播放的歌曲")
                        .font(.headline)
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 22)
        }
        .onReceive(vinylTimer) { _ in
            if store.isPlaying && displayMode == .vinyl {
                vinylAngle = (vinylAngle + 0.6).truncatingRemainder(dividingBy: 360)
            }
        }
        .sheet(isPresented: $showAudioEffects) {
            AudioEffectsSheet(effects: store.effects)
                .environmentObject(store)
        }
        .sheet(isPresented: $showLyricSources) {
            if let track {
                LyricSourcePickerSheet(track: track)
                    .environmentObject(store)
            }
        }
        .sheet(isPresented: $showLyricTiming) {
            if let track, let lyrics = store.lyrics {
                LyricTimingEditorSheet(track: track, lyrics: lyrics)
                    .environmentObject(store)
            }
        }
        .sheet(isPresented: $showLyricPoster) {
            if let track, let lyrics = store.lyrics {
                LyricPosterSheet(track: track, lyrics: lyrics)
                    .environmentObject(store)
            }
        }
    }

    private func ambientBackdrop(palette: ThemePalette) -> some View {
        ZStack {
            LinearGradient(
                colors: [
                    palette.tint,
                    palette.surfaceVariant,
                    palette.background
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            if let track {
                ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 0)
                    .ignoresSafeArea()
                    .blur(radius: 65)
                    .opacity(palette.isLight ? 0.14 : 0.24)
                    .allowsHitTesting(false)
            }
        }
    }

    private func topBar(palette: ThemePalette) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(palette.surfaceVariant.opacity(0.6)))
            }
            .buttonStyle(.plain)

            Spacer()

            Picker("显示模式", selection: $displayMode) {
                ForEach(DisplayMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 190)

            Spacer()

            Button {
                displayMode = (displayMode == .vinyl) ? .cover : .vinyl
            } label: {
                Image(systemName: displayMode == .vinyl ? "square.fill" : "opticaldisc")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(palette.surfaceVariant.opacity(0.6)))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func mainStage(track: Track, palette: ThemePalette) -> some View {
        switch displayMode {
        case .cover:
            VStack {
                Spacer(minLength: 8)
                ZStack {
                    ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 22)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 320, maxHeight: 320)
                        .shadow(color: Color.black.opacity(0.35), radius: 22, y: 12)
                        .overlay(
                            HStack(spacing: 0) {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) {
                                        performDoubleTapSeek(delta: -10)
                                    }
                                    .onTapGesture(count: 1) {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            displayMode = .vinyl
                                        }
                                    }
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) {
                                        performDoubleTapSeek(delta: 10)
                                    }
                                    .onTapGesture(count: 1) {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            displayMode = .vinyl
                                        }
                                    }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        )

                    if let indicator = seekIndicator {
                        HStack(spacing: 6) {
                            Image(systemName: indicator.symbol)
                                .font(.title3.weight(.bold))
                            Text(indicator.text)
                                .font(.headline.monospacedDigit().weight(.bold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .allowsHitTesting(false)
                    }
                }
                .offset(x: coverDragOffset)
                .rotationEffect(.degrees(Double(coverDragOffset) * 0.03))
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { value in
                            if abs(value.translation.width) > abs(value.translation.height) {
                                coverDragOffset = value.translation.width * 0.65
                            }
                        }
                        .onEnded { value in
                            let dx = value.translation.width
                            if abs(dx) > abs(value.translation.height) {
                                if dx < -70 {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    store.nextTrack()
                                } else if dx > 70 {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    store.previousTrack()
                                }
                            }
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                                coverDragOffset = 0
                            }
                        }
                )
                .animation(.easeOut(duration: 0.18), value: seekIndicator?.text)
                Spacer(minLength: 8)
            }

        case .vinyl:
            VStack {
                Spacer(minLength: 8)
                vinylDiscView(track: track, palette: palette)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            displayMode = .cover
                        }
                    }
                Spacer(minLength: 8)
            }

        case .lyrics:
            lyricsStage(track: track, palette: palette)
        }
    }

    private func vinylDiscView(track: Track, palette: ThemePalette) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(hex: 0x26262A), Color(hex: 0x0B0B0D), Color(hex: 0x1D1D22), Color(hex: 0x09090B)],
                        center: .center,
                        startRadius: 48,
                        endRadius: 150
                    )
                )
                .frame(width: 288, height: 288)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1.5)
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
                        .padding(24)
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
                        .padding(48)
                )
                .shadow(color: Color.black.opacity(0.42), radius: 20, y: 10)

            ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 64)
                .frame(width: 128, height: 128)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(palette.surface, lineWidth: 3)
                )

            Circle()
                .fill(palette.background)
                .frame(width: 18, height: 18)
                .overlay(
                    Circle()
                        .strokeBorder(palette.outline, lineWidth: 1)
                )
        }
        .rotationEffect(.degrees(vinylAngle))
    }

    private func lyricsStage(track: Track, palette: ThemePalette) -> some View {
        VStack(spacing: 8) {
            if let lyrics = store.lyrics, !lyrics.lines.isEmpty {
                HStack(spacing: 8) {
                    Button {
                        showLyricSources = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(lyrics.source)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.surfaceVariant.opacity(0.75)))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if lyrics.hasRomaji {
                        Button {
                            store.showRomaji.toggle()
                        } label: {
                            Text("罗")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(store.showRomaji ? palette.onPrimary : palette.textPrimary)
                                .frame(width: 26, height: 26)
                                .background(
                                    Circle().fill(store.showRomaji ? palette.primary : palette.surfaceVariant)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    if lyrics.hasTranslation {
                        Button {
                            store.showTranslation.toggle()
                        } label: {
                            Text("译")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(store.showTranslation ? palette.onPrimary : palette.textPrimary)
                                .frame(width: 26, height: 26)
                                .background(
                                    Circle().fill(store.showTranslation ? palette.primary : palette.surfaceVariant)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        showLyricTiming = true
                    } label: {
                        Image(systemName: "timer")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(store.currentTimingOverride.isDefault ? palette.textPrimary : palette.primary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(palette.surfaceVariant))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showLyricPoster = true
                    } label: {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(palette.surfaceVariant))
                    }
                    .buttonStyle(.plain)
                }

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            Spacer().frame(height: 16)

                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { idx, line in
                                let isActive = lyrics.isSynced && (activeLyricIndex == idx)

                                VStack(alignment: .leading, spacing: 4) {
                                    if line.isInterlude {
                                        Text("♪ ♪ ♪")
                                            .font(isActive ? .title2.weight(.bold) : .title3.weight(.medium))
                                            .foregroundStyle(isActive ? palette.primary : palette.textSecondary.opacity(0.45))
                                    } else {
                                        Text(line.text)
                                            .font(isActive ? .title2.weight(.bold) : .title3.weight(.medium))
                                            .foregroundStyle(isActive ? palette.textPrimary : palette.textSecondary.opacity(0.55))
                                    }

                                    if store.showRomaji, let romaji = line.romaji, !romaji.isEmpty {
                                        Text(romaji)
                                            .font(.caption)
                                            .foregroundStyle(isActive ? palette.primary.opacity(0.9) : palette.textSecondary.opacity(0.45))
                                    }

                                    if store.showTranslation, let trans = line.translation, !trans.isEmpty {
                                        Text(trans)
                                            .font(isActive ? .subheadline.weight(.medium) : .footnote)
                                            .foregroundStyle(isActive ? palette.textSecondary : palette.textSecondary.opacity(0.42))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .scaleEffect(isActive ? 1.02 : 1.0, anchor: .leading)
                                .animation(.easeOut(duration: 0.2), value: isActive)
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if lyrics.isSynced {
                                        store.seek(to: store.currentTimingOverride.effectiveTime(for: line))
                                    }
                                }
                            }

                            Spacer().frame(height: 48)
                        }
                    }
                    .onChange(of: activeLyricIndex) { newIndex in
                        guard let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(lyrics.lines[newIndex].id, anchor: .center)
                        }
                    }
                }
            } else if store.isLoadingLyrics {
                Spacer()
                ProgressView("正在匹配同步歌词...")
                    .foregroundStyle(palette.textSecondary)
                Spacer()
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 36))
                        .foregroundStyle(palette.textSecondary)
                    Text("暂无歌词")
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary)
                    if !store.isOffline {
                        HStack(spacing: 10) {
                            Button {
                                Task { await store.refreshLyrics(for: track, forceRefresh: true) }
                            } label: {
                                Label("重新获取歌词", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(palette.surfaceVariant))
                            }
                            .buttonStyle(.plain)

                            Button {
                                showLyricSources = true
                            } label: {
                                Label("切换歌词源", systemImage: "line.3.horizontal.decrease.circle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(palette.surfaceVariant))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer()
            }
        }
    }

    private func performDoubleTapSeek(delta: TimeInterval) {
        let target = max(0, min(effectiveDuration, store.position + delta))
        store.seek(to: target)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let symbol = delta < 0 ? "gobackward.10" : "goforward.10"
        let text = delta < 0 ? "-10s" : "+10s"
        seekIndicator = (symbol, text)
        seekIndicatorTask?.cancel()
        seekIndicatorTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 850_000_000)
            if !Task.isCancelled {
                seekIndicator = nil
            }
        }
    }

    private func glassFeaturePillsRow(palette: ThemePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 1. Best Part (跳到高潮) glass pill
                Button {
                    Task { await store.jumpToBestPart() }
                } label: {
                    HStack(spacing: 5) {
                        if store.isLoadingBestPart {
                            ProgressView()
                                .scaleEffect(0.7)
                                .tint(palette.primary)
                        } else {
                            Image(systemName: "flame.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.error)
                        }
                        Text(store.t("player.best_part"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                        if let best = store.bestPartSeconds {
                            Text(Formatters.duration(best))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.outline.opacity(0.65), lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                // 2. One-Tap Vibe Presets quick menu
                Menu {
                    ForEach(VibePreset.allCases) { vibe in
                        Button {
                            store.effects.applyVibePreset(vibe)
                            store.showToast("\(store.t("vibe.applied")): \(store.t(vibe.localizationKey))")
                        } label: {
                            Label(
                                "\(store.t(vibe.localizationKey)) (\(String(format: "%.2gx", vibe.speed)))",
                                systemImage: store.effects.activeVibe == vibe ? "checkmark" : vibe.iconName
                            )
                        }
                    }
                } label: {
                    let active = store.effects.activeVibe
                    HStack(spacing: 5) {
                        Image(systemName: active.iconName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active == .normal ? palette.textSecondary : palette.primary)
                        Text(store.t(active.localizationKey))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active == .normal ? palette.textPrimary : palette.primary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            active == .normal ? palette.outline.opacity(0.65) : palette.primary.opacity(0.7),
                            lineWidth: 0.7
                        )
                    )
                }

                // 3. Audio Format glass pill
                if let format = store.currentAudioFormat {
                    HStack(spacing: 5) {
                        Image(systemName: format.isOffline ? "arrow.down.circle.fill" : "hifispeaker.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(format.isOffline ? palette.tertiary : palette.primary)
                        Text(format.badgeText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.outline.opacity(0.65), lineWidth: 0.7))
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func trackInfoAndActions(track: Track, palette: ThemePalette) -> some View {
        let isFav = store.isFavorite(track.id)
        let isDownloaded = store.downloadedIds.contains(track.id)
        let isDownloading = store.activeDownloadIds.contains(track.id)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text(track.displayArtist)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                store.toggleFavorite(track)
            } label: {
                Image(systemName: isFav ? "heart.fill" : "heart")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(isFav ? palette.error : palette.textSecondary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)

            Button {
                if isDownloaded {
                    store.showToast("该歌曲已离线缓存")
                } else {
                    store.downloadTrack(track)
                }
            } label: {
                Group {
                    if isDownloading {
                        ProgressView()
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(isDownloaded ? palette.tertiary : palette.textSecondary)
                    }
                }
                .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .disabled(isDownloading || (store.isOffline && !isDownloaded))
        }
    }

    private func scrubberSection(palette: ThemePalette) -> some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { min(displayedPosition, effectiveDuration) },
                    set: { newValue in
                        scrubPosition = newValue
                    }
                ),
                in: 0...effectiveDuration,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        store.seek(to: scrubPosition)
                    } else {
                        scrubPosition = store.position
                    }
                }
            )
            .tint(palette.primary)

            HStack {
                Text(Formatters.duration(displayedPosition))
                Spacer()
                Text(Formatters.duration(effectiveDuration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(palette.textSecondary)
        }
    }

    private func transportControls(palette: ThemePalette) -> some View {
        HStack {
            Button {
                store.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(store.shuffle ? palette.primary : palette.textSecondary)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                store.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                store.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(palette.primary)
                        .frame(width: 68, height: 68)
                    if store.isBuffering {
                        ProgressView()
                            .tint(palette.onPrimary)
                    } else {
                        Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(palette.onPrimary)
                            .offset(x: store.isPlaying ? 0 : 2)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                store.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                store.cycleRepeatMode()
            } label: {
                Image(systemName: store.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(store.repeatMode == .off ? palette.textSecondary : palette.primary)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
    }

    private func bottomUtilityBar(palette: ThemePalette) -> some View {
        HStack(spacing: 10) {
            Button {
                displayMode = (displayMode == .lyrics) ? .cover : .lyrics
            } label: {
                Label("歌词", systemImage: "text.quote")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(displayMode == .lyrics ? palette.primary : palette.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(palette.surfaceVariant.opacity(0.75)))
            }
            .buttonStyle(.plain)

            Button {
                showAudioEffects = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3")
                    if store.effects.sleepTimerMode != .off {
                        Image(systemName: "moon.zzz.fill")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle((store.effects.eqState.enabled || store.effects.sleepTimerMode != .off) ? palette.primary : palette.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(palette.surfaceVariant.opacity(0.75)))
            }
            .buttonStyle(.plain)

            Spacer()

            if store.isOffline {
                Label("离线播放", systemImage: "wifi.slash")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.tertiary)
            } else if store.isWeakNetwork {
                Label("弱网低码率", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.tertiary)
            }

            Spacer()

            AirPlayRoutePicker(tintColor: UIColor(palette.textPrimary))
                .frame(width: 36, height: 36)
        }
    }
}

struct AirPlayRoutePicker: UIViewRepresentable {
    let tintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = tintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = tintColor
    }
}
