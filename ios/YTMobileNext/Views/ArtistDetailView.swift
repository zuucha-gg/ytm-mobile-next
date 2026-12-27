import SwiftUI

struct ArtistDetailView: View {
    @EnvironmentObject private var store: AppStore

    let summary: PlaylistSummary

    @State private var detail: CollectionDetail?
    @State private var topTracks: [Track] = []
    @State private var allSongs: [Track] = []
    @State private var allSongsContinuation: String?
    @State private var isLoading = false
    @State private var isLoadingAllSongs = false
    @State private var showAllSongsMode = false

    private var activeTracks: [Track] {
        showAllSongsMode ? allSongs : topTracks
    }

    var body: some View {
        let palette = store.theme.palette

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 12) {
                    ArtworkImage(
                        urlString: (detail?.artwork.isEmpty == false) ? (detail?.artwork ?? "") : summary.artwork,
                        cornerRadius: 88,
                        fallbackSymbol: "person.fill"
                    )
                    .frame(width: 176, height: 176)
                    .shadow(color: Color.black.opacity(0.32), radius: 16, y: 8)

                    Text((detail?.title.isEmpty == false) ? (detail?.title ?? "") : summary.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(palette.textPrimary)
                        .multilineTextAlignment(.center)

                    if let sub = detail?.subtitle, !sub.isEmpty {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 24)
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 12) {
                    Button {
                        guard !activeTracks.isEmpty else { return }
                        store.playQueue(activeTracks, startAt: 0)
                    } label: {
                        HStack {
                            Spacer()
                            Label("播放全部", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        .foregroundStyle(palette.onPrimary)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.primary))
                    }
                    .buttonStyle(.plain)
                    .disabled(activeTracks.isEmpty)

                    Button {
                        guard !activeTracks.isEmpty else { return }
                        store.downloadPlaylist(title: summary.title, tracks: activeTracks)
                    } label: {
                        HStack {
                            Spacer()
                            Label("离线下载", systemImage: "arrow.down.circle")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        .foregroundStyle(palette.textPrimary)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.surfaceVariant))
                    }
                    .buttonStyle(.plain)
                    .disabled(activeTracks.isEmpty || store.isOffline)
                }
                .padding(.horizontal, 16)

                Picker("艺人曲目视图", selection: $showAllSongsMode) {
                    Text("热门歌曲 (\(topTracks.count))").tag(false)
                    Text("全部歌曲 (\(allSongs.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .onChange(of: showAllSongsMode) { isAll in
                    if isAll && allSongs.isEmpty {
                        Task { await loadAllSongs() }
                    }
                }

                if (isLoading && topTracks.isEmpty) || (showAllSongsMode && isLoadingAllSongs && allSongs.isEmpty) {
                    HStack {
                        Spacer()
                        ProgressView("正在加载艺人歌曲...")
                            .padding(.vertical, 36)
                        Spacer()
                    }
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(activeTracks.enumerated()), id: \.offset) { idx, track in
                            TrackRowView(track: track, indexNumber: idx + 1, showQueueButton: true) {
                                store.play(track: track, in: activeTracks)
                            }
                        }
                    }
                    .padding(.horizontal, 4)

                    if showAllSongsMode, let cont = allSongsContinuation, !cont.isEmpty, !store.isOffline {
                        HStack {
                            Spacer()
                            Button {
                                Task { await loadMoreAllSongs(token: cont) }
                            } label: {
                                Label(isLoadingAllSongs ? "加载中..." : "加载更多歌曲", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                                    .background(Capsule().fill(palette.surfaceVariant))
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoadingAllSongs)
                            Spacer()
                        }
                    }
                }

                if let shelves = detail?.shelves, !shelves.isEmpty {
                    ForEach(shelves) { shelf in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(shelf.title)
                                .font(.headline)
                                .foregroundStyle(palette.textPrimary)
                                .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(shelf.items) { item in
                                        if let col = item.collection {
                                            NavigationLink(value: col) {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    ArtworkImage(urlString: col.artwork, cornerRadius: col.isArtist ? 64 : 12)
                                                        .frame(width: 128, height: 128)
                                                    Text(col.title)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(palette.textPrimary)
                                                        .lineLimit(2)
                                                }
                                                .frame(width: 128, alignment: .leading)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 108)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: summary.id) {
            await loadArtist()
        }
    }

    private func loadArtist() async {
        isLoading = true
        defer { isLoading = false }
        if let loaded = try? await store.loadCollection(summary) {
            detail = loaded
            topTracks = loaded.tracks
        }
    }

    private func loadAllSongs() async {
        guard !isLoadingAllSongs else { return }
        isLoadingAllSongs = true
        defer { isLoadingAllSongs = false }

        if let songsBrowseId = detail?.artistSongsBrowseId, !songsBrowseId.isEmpty {
            if let loaded = try? await store.loadCollection(browseId: songsBrowseId, titleHint: summary.title) {
                allSongs = loaded.tracks
                allSongsContinuation = loaded.continuation
                if !allSongs.isEmpty { return }
            }
        }

        // Fallback: search artist name to fetch comprehensive all-songs list
        if let res = try? await store.client.search(query: summary.title) {
            var seen = Set<String>()
            let combined = (topTracks + res.tracks).filter { seen.insert($0.id).inserted }
            allSongs = combined
            allSongsContinuation = res.continuation
        } else {
            allSongs = topTracks
        }
    }

    private func loadMoreAllSongs(token: String) async {
        guard !isLoadingAllSongs else { return }
        isLoadingAllSongs = true
        defer { isLoadingAllSongs = false }
        if let browseId = detail?.artistSongsBrowseId, !browseId.isEmpty,
           let more = try? await store.loadCollection(browseId: browseId, continuation: token) {
            let existing = Set(allSongs.map(\.id))
            allSongs.append(contentsOf: more.tracks.filter { !existing.contains($0.id) })
            allSongsContinuation = more.continuation
        } else {
            allSongsContinuation = nil
        }
    }
}
