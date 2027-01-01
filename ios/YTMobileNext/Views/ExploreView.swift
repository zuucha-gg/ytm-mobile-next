import SwiftUI

struct ExploreView: View {
    @EnvironmentObject private var store: AppStore

    private struct ExploreCategory: Identifiable {
        let id: String
        let title: String
        let icon: String
        let query: String
    }

    private let categories: [ExploreCategory] = [
        ExploreCategory(id: "charts", title: "全球排行榜", icon: "chart.line.uptrend.xyaxis", query: "Top 100 Songs Global Charts"),
        ExploreCategory(id: "new", title: "新歌首发", icon: "sparkles", query: "New Music Releases 2026"),
        ExploreCategory(id: "moods", title: "心情与流派", icon: "guitars.fill", query: "Chill Pop Lo-Fi Focus"),
        ExploreCategory(id: "jpop", title: "日语热歌", icon: "music.mic", query: "J-Pop Anime Hits"),
        ExploreCategory(id: "mandopop", title: "华语精选", icon: "music.note", query: "华语流行 热歌榜")
    ]

    @State private var selectedCategory: ExploreCategory?
    @State private var categoryTracks: [Track] = []
    @State private var isLoadingCategory = false

    var body: some View {
        let palette = store.theme.palette

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                musicReelsBanner(palette: palette)

                quickCategoryGrid(palette: palette)

                if let activeCat = selectedCategory {
                    categoryResultsSection(category: activeCat, palette: palette)
                }

                if store.isLoadingExplore && store.exploreShelves.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView("正在加载探索内容...")
                            .padding(.vertical, 40)
                        Spacer()
                    }
                } else if store.exploreShelves.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "safari")
                            .font(.system(size: 38))
                            .foregroundStyle(palette.textSecondary)
                        Text(store.isOffline ? "离线状态下无法加载探索内容" : "暂无探索推荐")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                } else {
                    ForEach(store.exploreShelves) { shelf in
                        exploreShelfSection(shelf: shelf, palette: palette)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 108)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(store.t("nav.explore"))
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            await store.loadExplore(force: true)
        }
        .task {
            await store.loadExplore()
        }
    }

    private func musicReelsBanner(palette: ThemePalette) -> some View {
        NavigationLink {
            MusicReelsView()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.primary)
                        .frame(width: 44, height: 44)
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.onPrimary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.t("reels.title"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(palette.textPrimary)
                    Text(store.t("reels.subtitle"))
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.outline.opacity(0.6), lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func quickCategoryGrid(palette: ThemePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(categories) { cat in
                    let isSelected = selectedCategory?.id == cat.id
                    Button {
                        if isSelected {
                            selectedCategory = nil
                            categoryTracks = []
                        } else {
                            selectedCategory = cat
                            Task { await loadCategory(cat) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: cat.icon)
                                .font(.caption.weight(.semibold))
                            Text(cat.title)
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(isSelected ? palette.onPrimary : palette.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            Capsule().fill(isSelected ? palette.primary : palette.surface)
                        )
                        .overlay(
                            Capsule().strokeBorder(palette.outline.opacity(0.6), lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func categoryResultsSection(category: ExploreCategory, palette: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(category.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                if !categoryTracks.isEmpty {
                    Button {
                        store.playQueue(categoryTracks, startAt: 0)
                    } label: {
                        Label("全部播放", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)

            if isLoadingCategory {
                HStack {
                    Spacer()
                    ProgressView().padding(.vertical, 20)
                    Spacer()
                }
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(categoryTracks.prefix(12))) { track in
                        TrackRowView(track: track, showQueueButton: true) {
                            store.play(track: track, in: categoryTracks)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private func exploreShelfSection(shelf: HomeShelf, palette: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shelf.title.isEmpty ? "探索精选" : shelf.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(shelf.items) { item in
                        if let col = item.collection {
                            NavigationLink(value: col) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkImage(urlString: col.artwork, cornerRadius: col.isArtist ? 70 : 12)
                                        .frame(width: 140, height: 140)
                                    Text(col.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(2)
                                    if !col.subtitle.isEmpty {
                                        Text(col.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(palette.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(width: 140, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        } else if let track = item.track {
                            Button {
                                store.play(track: track, in: shelf.tracks)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 12)
                                        .frame(width: 140, height: 140)
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(2)
                                    Text(track.displayArtist)
                                        .font(.caption)
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 140, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func loadCategory(_ category: ExploreCategory) async {
        guard !store.isOffline else { return }
        isLoadingCategory = true
        defer { isLoadingCategory = false }
        if let res = try? await store.client.search(query: category.query) {
            categoryTracks = res.tracks
        }
    }
}
