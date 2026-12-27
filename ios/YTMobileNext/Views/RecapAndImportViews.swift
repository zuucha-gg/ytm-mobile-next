import SwiftUI

// MARK: - 1. Local Listening Recap View

struct ListeningRecapView: View {
    @EnvironmentObject private var store: AppStore

    private struct RankedArtist: Identifiable {
        let id: String
        let name: String
        let playCount: Int
        let totalMinutes: Int
    }

    private struct RankedSong: Identifiable {
        let id: String
        let track: Track
        let playCount: Int
    }

    private var totalMinutes: Int {
        Int(store.listeningHistory.reduce(0.0) { $0 + $1.durationSeconds } / 60.0)
    }

    private var topSongs: [RankedSong] {
        var counts: [String: (count: Int, record: ListeningRecord)] = [:]
        for item in store.listeningHistory {
            if let existing = counts[item.trackId] {
                counts[item.trackId] = (existing.count + 1, existing.record)
            } else {
                counts[item.trackId] = (1, item)
            }
        }
        return counts.values
            .sorted { $0.count > $1.count }
            .prefix(10)
            .map { entry in
                RankedSong(
                    id: entry.record.trackId,
                    track: Track(
                        id: entry.record.trackId,
                        title: entry.record.title,
                        artist: entry.record.artist,
                        artwork: entry.record.artwork,
                        durationSeconds: entry.record.durationSeconds
                    ),
                    playCount: entry.count
                )
            }
    }

    private var topArtists: [RankedArtist] {
        var stats: [String: (count: Int, seconds: Double)] = [:]
        for item in store.listeningHistory {
            let name = item.artist.isEmpty ? "Unknown Artist" : item.artist
            let prev = stats[name] ?? (0, 0)
            stats[name] = (prev.count + 1, prev.seconds + item.durationSeconds)
        }
        return stats
            .map { RankedArtist(id: $0.key, name: $0.key, playCount: $0.value.count, totalMinutes: Int($0.value.seconds / 60.0)) }
            .sorted { $0.playCount > $1.playCount }
            .prefix(8)
            .map { $0 }
    }

    var body: some View {
        let palette = store.theme.palette

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    statCard(
                        icon: "clock.fill",
                        value: "\(totalMinutes) 分钟",
                        label: "累计聆听时长",
                        palette: palette
                    )
                    statCard(
                        icon: "music.note",
                        value: "\(store.listeningHistory.count) 次",
                        label: "完整播放次数",
                        palette: palette
                    )
                }
                .padding(.horizontal, 16)

                if !topArtists.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("最常听艺人")
                            .font(.headline)
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 16)

                        VStack(spacing: 8) {
                            ForEach(Array(topArtists.enumerated()), id: \.element.id) { idx, artist in
                                HStack(spacing: 12) {
                                    Text("#\(idx + 1)")
                                        .font(.subheadline.monospacedDigit().weight(.bold))
                                        .foregroundStyle(palette.primary)
                                        .frame(width: 28, alignment: .leading)
                                    Text(artist.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(artist.playCount) 次 · \(artist.totalMinutes) 分钟")
                                        .font(.caption)
                                        .foregroundStyle(palette.textSecondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.surface))
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if !topSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最常听歌曲")
                                .font(.headline)
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            Button {
                                store.playQueue(topSongs.map(\.track), startAt: 0)
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)

                        VStack(spacing: 2) {
                            ForEach(Array(topSongs.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 0) {
                                    TrackRowView(track: item.track, indexNumber: idx + 1, showQueueButton: true) {
                                        store.play(track: item.track, in: topSongs.map(\.track))
                                    }
                                    Text("\(item.playCount)次")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.textSecondary)
                                        .padding(.trailing, 14)
                                }
                            }
                        }
                    }
                }

                if store.listeningHistory.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.system(size: 38))
                            .foregroundStyle(palette.textSecondary)
                        Text("暂无听歌统计数据")
                            .font(.headline)
                            .foregroundStyle(palette.textPrimary)
                        Text("播放歌曲满 30 秒后会自动计入本地听歌报告。")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 108)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(store.t("nav.recap"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statCard(icon: String, value: String, label: String, palette: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(palette.primary)
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(palette.textPrimary)
            Text(label)
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.outline.opacity(0.6), lineWidth: 0.6))
    }
}

// MARK: - 2. External Playlist Import & Health Check View

struct ExternalPlaylistImportView: View {
    @EnvironmentObject private var store: AppStore

    @State private var rawInput: String = ""
    @State private var playlistName: String = "导入歌单"
    @State private var candidates: [ImportedTrackCandidate] = []
    @State private var diagnostics: PlaylistImportDiagnostics = PlaylistImportDiagnostics()
    @State private var isImporting = false
    @State private var progressDone = 0
    @State private var progressTotal = 0

    private var matchedUniqueTracks: [Track] {
        candidates.compactMap { item in
            (!item.isDuplicate && !item.isUnavailable) ? item.matchedTrack : nil
        }
    }

    var body: some View {
        let palette = store.theme.palette

        List {
            Section("粘贴外部歌单链接或曲目列表") {
                Text("支持 Spotify / 网易云音乐 / QQ 音乐 / Apple Music / YouTube 歌单链接，或每行一首「歌名 - 歌手」。")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)

                TextField("歌单名称", text: $playlistName)
                    .foregroundStyle(palette.textPrimary)

                TextEditor(text: $rawInput)
                    .frame(minHeight: 110)
                    .font(.footnote)
                    .scrollContentBackground(.hidden)
                    .background(palette.surfaceVariant.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    Task { await startBatchImport() }
                } label: {
                    HStack {
                        Spacer()
                        if isImporting {
                            ProgressView()
                                .padding(.trailing, 6)
                            Text("正在匹配 \(progressDone)/\(progressTotal)...")
                        } else {
                            Label("解析并批量匹配 + 健康检查", systemImage: "wand.and.stars")
                        }
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onPrimary)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.primary))
                }
                .buttonStyle(.plain)
                .disabled(isImporting || rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isOffline)
            }
            .listRowBackground(palette.surface)

            if !candidates.isEmpty {
                Section("健康检查诊断") {
                    HStack {
                        Label("解析总数", systemImage: "list.number")
                        Spacer()
                        Text("\(diagnostics.totalParsed)")
                            .foregroundStyle(palette.textSecondary)
                    }
                    HStack {
                        Label("匹配成功", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(palette.tertiary)
                        Spacer()
                        Text("\(diagnostics.matchedCount)")
                            .foregroundStyle(palette.tertiary)
                    }
                    HStack {
                        Label("重复曲目", systemImage: "doc.on.doc")
                            .foregroundStyle(diagnostics.duplicateCount > 0 ? palette.error : palette.textSecondary)
                        Spacer()
                        Text("\(diagnostics.duplicateCount)")
                            .foregroundStyle(diagnostics.duplicateCount > 0 ? palette.error : palette.textSecondary)
                    }
                    HStack {
                        Label("未找到 / 不可用", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(diagnostics.unavailableCount > 0 ? palette.error : palette.textSecondary)
                        Spacer()
                        Text("\(diagnostics.unavailableCount)")
                            .foregroundStyle(diagnostics.unavailableCount > 0 ? palette.error : palette.textSecondary)
                    }

                    if !matchedUniqueTracks.isEmpty {
                        Button {
                            let finalTitle = playlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入歌单" : playlistName
                            store.createLocalPlaylist(
                                title: finalTitle,
                                subtitle: "外部导入 · \(matchedUniqueTracks.count) 首",
                                tracks: matchedUniqueTracks
                            )
                        } label: {
                            Label("保存为本地歌单（去重后 \(matchedUniqueTracks.count) 首）", systemImage: "folder.badge.plus")
                                .foregroundStyle(palette.primary)
                        }

                        Button {
                            store.playQueue(matchedUniqueTracks, startAt: 0)
                            store.showToast("已将 \(matchedUniqueTracks.count) 首歌曲加入播放队列")
                        } label: {
                            Label("全部加入队列并播放", systemImage: "play.circle.fill")
                                .foregroundStyle(palette.tertiary)
                        }
                    }
                }
                .listRowBackground(palette.surface)

                Section("匹配详情") {
                    ForEach(candidates) { item in
                        HStack(spacing: 10) {
                            Image(systemName: statusIcon(for: item))
                                .foregroundStyle(statusColor(for: item, palette: palette))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.matchedTrack?.title ?? item.rawLine)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text(statusSubtitle(for: item))
                                    .font(.caption2)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                }
                .listRowBackground(palette.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(store.t("nav.import"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusIcon(for item: ImportedTrackCandidate) -> String {
        if item.isUnavailable { return "xmark.circle.fill" }
        if item.isDuplicate { return "doc.on.doc.fill" }
        return "checkmark.circle.fill"
    }

    private func statusColor(for item: ImportedTrackCandidate, palette: ThemePalette) -> Color {
        if item.isUnavailable { return palette.error }
        if item.isDuplicate { return Color.orange }
        return palette.tertiary
    }

    private func statusSubtitle(for item: ImportedTrackCandidate) -> String {
        if item.isUnavailable { return "未匹配到可用曲目：\(item.rawLine)" }
        let artist = item.matchedTrack?.displayArtist ?? ""
        if item.isDuplicate { return "\(artist) · 重复曲目（保存时自动去重）" }
        return artist
    }

    private func startBatchImport() async {
        isImporting = true
        candidates = []
        progressDone = 0
        progressTotal = 0
        defer { isImporting = false }

        let parsed = await PlaylistImporter.parseInputLines(rawInput)
        if !parsed.playlistTitle.isEmpty && playlistName == "导入歌单" {
            playlistName = parsed.playlistTitle
        }
        let queries = parsed.queries
        progressTotal = queries.count
        guard !queries.isEmpty else {
            store.showToast("未识别到有效曲目，请粘贴「歌名 - 歌手」文本或公开歌单链接")
            return
        }

        var working: [ImportedTrackCandidate] = []
        for q in queries {
            if Task.isCancelled { break }
            let matched = (try? await store.client.search(query: q))?.tracks.first
            working.append(ImportedTrackCandidate(rawLine: q, query: q, matchedTrack: matched))
            progressDone += 1
        }

        let result = PlaylistImporter.diagnose(working)
        candidates = result.updated
        diagnostics = result.diagnostics
    }
}

// MARK: - 3. Local Playlist Detail View

struct LocalPlaylistDetailView: View {
    @EnvironmentObject private var store: AppStore

    let playlist: LocalPlaylist

    var body: some View {
        let palette = store.theme.palette

        List {
            Section {
                HStack(spacing: 12) {
                    Button {
                        guard !playlist.tracks.isEmpty else { return }
                        store.playQueue(playlist.tracks, startAt: 0)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(palette.primary))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.downloadPlaylist(title: playlist.title, tracks: playlist.tracks)
                    } label: {
                        Label("全部离线下载", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(palette.surfaceVariant))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isOffline || playlist.tracks.isEmpty)
                }
            }
            .listRowBackground(Color.clear)

            Section("共 \(playlist.tracks.count) 首") {
                ForEach(Array(playlist.tracks.enumerated()), id: \.offset) { idx, track in
                    TrackRowView(track: track, indexNumber: idx + 1, showQueueButton: true) {
                        store.play(track: track, in: playlist.tracks)
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 88)
        }
    }
}
