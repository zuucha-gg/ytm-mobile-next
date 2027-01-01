import SwiftUI
import UIKit

struct MusicReelsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    @State private var feedTracks: [Track] = []
    @State private var currentIndex: Int = 0
    @State private var dragOffset: CGFloat = 0
    @State private var showLyricsPreview: Bool = false
    @State private var showFullPlayer: Bool = false
    @State private var isLoadingFeed: Bool = false

    private var activeTrack: Track? {
        guard feedTracks.indices.contains(currentIndex) else { return nil }
        return feedTracks[currentIndex]
    }

    var body: some View {
        let palette = store.theme.palette

        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if feedTracks.isEmpty {
                    emptyOrLoadingView(palette: palette)
                } else {
                    ZStack {
                        ForEach(visibleIndices, id: \.self) { idx in
                            let track = feedTracks[idx]
                            let relativeOffset = CGFloat(idx - currentIndex) * geo.size.height + dragOffset
                            reelCard(track: track, index: idx, size: geo.size, palette: palette)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .offset(y: relativeOffset)
                        }
                    }
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 16)
                            .onChanged { value in
                                let translation = value.translation.height
                                // Soft resistance at boundaries
                                if (currentIndex == 0 && translation > 0) ||
                                    (currentIndex == feedTracks.count - 1 && translation < 0) {
                                    dragOffset = translation * 0.25
                                } else {
                                    dragOffset = translation
                                }
                            }
                            .onEnded { value in
                                let threshold = min(110, geo.size.height * 0.16)
                                let velocity = value.predictedEndTranslation.height - value.translation.height
                                var nextIdx = currentIndex
                                if value.translation.height < -threshold || velocity < -180 {
                                    nextIdx = min(feedTracks.count - 1, currentIndex + 1)
                                } else if value.translation.height > threshold || velocity > 180 {
                                    nextIdx = max(0, currentIndex - 1)
                                }
                                if nextIdx != currentIndex {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                    currentIndex = nextIdx
                                    dragOffset = 0
                                }
                            }
                    )
                }

                topOverlay(palette: palette)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await loadFeedIfNeeded()
        }
        .onChange(of: currentIndex) { newIndex in
            playTrack(at: newIndex)
        }
        .sheet(isPresented: $showFullPlayer) {
            NowPlayingSheet()
                .environmentObject(store)
        }
    }

    private var visibleIndices: [Int] {
        guard !feedTracks.isEmpty else { return [] }
        let lower = max(0, currentIndex - 1)
        let upper = min(feedTracks.count - 1, currentIndex + 1)
        return Array(lower...upper)
    }

    private func topOverlay(palette: ThemePalette) -> some View {
        VStack {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 1) {
                    Text(store.t("reels.title"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(Color.white)
                    if !feedTracks.isEmpty {
                        Text("\(currentIndex + 1) / \(feedTracks.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.75))
                    }
                }

                Spacer()

                if let format = store.currentAudioFormat, store.currentTrack?.id == activeTrack?.id {
                    HStack(spacing: 4) {
                        Image(systemName: format.isOffline ? "arrow.down.circle.fill" : "hifispeaker.fill")
                            .font(.caption2.weight(.semibold))
                        Text(format.badgeText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Spacer()
        }
    }

    private func reelCard(track: Track, index: Int, size: CGSize, palette: ThemePalette) -> some View {
        let isCurrent = (index == currentIndex)
        let isPlayingThis = isCurrent && store.currentTrack?.id == track.id && store.isPlaying
        let isFav = store.isFavorite(track.id)
        let isDownloaded = store.downloadedIds.contains(track.id)
        let isDownloading = store.activeDownloadIds.contains(track.id)

        return ZStack {
            // Full-bleed blurred album art backdrop
            ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 0)
                .frame(width: size.width, height: size.height)
                .scaledToFill()
                .blur(radius: 42)
                .scaleEffect(1.18)
                .clipped()
                .allowsHitTesting(false)

            LinearGradient(
                colors: [
                    Color.black.opacity(0.55),
                    Color.black.opacity(0.28),
                    Color.black.opacity(0.78)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 18) {
                Spacer(minLength: 72)

                // Center card: Artwork or Synced Lyrics Preview
                ZStack {
                    if showLyricsPreview && isCurrent {
                        syncedLyricsCard(track: track, palette: palette)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else {
                        ZStack {
                            ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 24)
                                .aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: min(size.width - 76, 310), maxHeight: min(size.width - 76, 310))
                                .shadow(color: Color.black.opacity(0.45), radius: 24, y: 12)

                            if isCurrent && !isPlayingThis {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 36, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .padding(22)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                        }
                        .onTapGesture {
                            if store.currentTrack?.id == track.id {
                                store.togglePlayPause()
                            } else {
                                playTrack(at: index)
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(.easeInOut(duration: 0.24), value: showLyricsPreview)

                Spacer(minLength: 12)

                // Bottom info + right action rail
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(track.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.white)
                            .lineLimit(2)

                        Text(track.displayArtist)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.82))
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Button {
                                Task { await store.jumpToBestPart() }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "flame.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.error)
                                    Text(store.t("player.best_part"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.white)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)

                            Button {
                                showFullPlayer = true
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.caption2.weight(.semibold))
                                    Text(store.t("reels.open_player"))
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer(minLength: 4)

                    // Vertical Action Rail
                    VStack(spacing: 16) {
                        reelActionButton(
                            symbol: isFav ? "heart.fill" : "heart",
                            tint: isFav ? palette.error : .white
                        ) {
                            store.toggleFavorite(track)
                        }

                        reelActionButton(
                            symbol: isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle",
                            tint: isDownloaded ? palette.tertiary : .white,
                            isLoading: isDownloading
                        ) {
                            if isDownloaded {
                                store.showToast("该歌曲已离线缓存")
                            } else {
                                store.downloadTrack(track)
                            }
                        }

                        reelActionButton(
                            symbol: "text.quote",
                            tint: showLyricsPreview ? palette.primary : .white
                        ) {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                showLyricsPreview.toggle()
                            }
                        }

                        reelActionButton(
                            symbol: isPlayingThis ? "pause.fill" : "play.fill",
                            tint: .white
                        ) {
                            if store.currentTrack?.id == track.id {
                                store.togglePlayPause()
                            } else {
                                playTrack(at: index)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 108)
            }
        }
    }

    private func syncedLyricsCard(track: Track, palette: ThemePalette) -> some View {
        let lines = store.lyrics?.lines ?? []
        let activeIdx = activeLyricIndex(lines: lines)

        return VStack(spacing: 10) {
            HStack {
                Label(store.t("reels.lyrics"), systemImage: "text.quote")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        showLyricsPreview = false
                    }
                } label: {
                    Image(systemName: "photo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(6)
                        .background(Color.white.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if store.isLoadingLyrics {
                Spacer()
                ProgressView()
                    .tint(Color.white)
                Spacer()
            } else if lines.isEmpty {
                Spacer()
                Image(systemName: "text.quote")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.white.opacity(0.5))
                Text(store.t("reels.no_lyrics"))
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.75))
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                                let isActive = idx == activeIdx
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.text)
                                        .font(isActive ? .title3.weight(.bold) : .body.weight(.medium))
                                        .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.52))
                                    if store.showTranslation, let trans = line.translation, !trans.isEmpty {
                                        Text(trans)
                                            .font(.caption)
                                            .foregroundStyle(Color.white.opacity(isActive ? 0.85 : 0.4))
                                    }
                                }
                                .id(idx)
                                .onTapGesture {
                                    let t = store.currentTimingOverride.effectiveTime(for: line)
                                    store.seek(to: t)
                                }
                            }
                        }
                        .padding(.vertical, 16)
                    }
                    .onChange(of: activeIdx) { newVal in
                        if let newVal {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(newVal, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: 330, maxHeight: 330)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
        )
    }

    private func reelActionButton(
        symbol: String,
        tint: Color,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .tint(Color.white)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 46, height: 46)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func emptyOrLoadingView(palette: ThemePalette) -> some View {
        VStack(spacing: 14) {
            if isLoadingFeed {
                ProgressView()
                    .tint(Color.white)
                Text(store.t("reels.subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.8))
            } else {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 42))
                    .foregroundStyle(Color.white.opacity(0.6))
                Text(store.t("reels.subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.8))
                Button {
                    Task { await loadFeedIfNeeded(force: true) }
                } label: {
                    Label("刷新推荐", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onPrimary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(palette.primary))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func activeLyricIndex(lines: [LyricLine]) -> Int? {
        guard let lyrics = store.lyrics, lyrics.isSynced, !lines.isEmpty else { return nil }
        let pos = store.position + 0.15
        let override = store.currentTimingOverride
        var matched: Int?
        for (idx, line) in lines.enumerated() {
            if override.effectiveTime(for: line) <= pos {
                matched = idx
            } else {
                break
            }
        }
        return matched
    }

    private func loadFeedIfNeeded(force: Bool = false) async {
        if !force && !feedTracks.isEmpty { return }
        isLoadingFeed = true
        defer { isLoadingFeed = false }

        if store.exploreShelves.isEmpty && !store.isOffline {
            await store.loadExplore()
        }
        if store.homeShelves.isEmpty && !store.isOffline {
            await store.loadHome()
        }

        var collected: [Track] = []
        var seen = Set<String>()

        func appendUnique(_ tracks: [Track]) {
            for t in tracks where !seen.contains(t.id) {
                seen.insert(t.id)
                collected.append(t)
            }
        }

        for shelf in store.exploreShelves {
            appendUnique(shelf.tracks)
        }
        for shelf in store.homeShelves {
            appendUnique(shelf.tracks)
        }
        appendUnique(store.favorites)
        appendUnique(store.recents)

        if collected.isEmpty && !store.isOffline {
            if let results = try? await store.client.search(query: "Top Songs Global Hits") {
                appendUnique(results.tracks)
            }
        }

        feedTracks = Array(collected.prefix(30))
        if !feedTracks.isEmpty {
            currentIndex = 0
            playTrack(at: 0)
        }
    }

    private func playTrack(at index: Int) {
        guard feedTracks.indices.contains(index) else { return }
        let track = feedTracks[index]
        if store.currentTrack?.id != track.id {
            store.play(track: track, in: feedTracks)
        }
    }
}
