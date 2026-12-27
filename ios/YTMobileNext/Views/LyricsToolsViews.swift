import SwiftUI
import UIKit

// MARK: - 1. Lyric Source Picker Sheet

struct LyricSourcePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    let track: Track

    var body: some View {
        let palette = store.theme.palette

        NavigationStack {
            List {
                Section("选择并固定当前歌曲歌词源（6 源）") {
                    ForEach(LyricSource.allCases) { source in
                        let selected = store.currentLyricSource == source
                        Button {
                            Task {
                                await store.selectLyricSource(source, for: track)
                                dismiss()
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.displayName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.textPrimary)
                                    Text(sourceSubtitle(source))
                                        .font(.caption2)
                                        .foregroundStyle(palette.textSecondary)
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "pin.fill")
                                        .foregroundStyle(palette.primary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowBackground(palette.surface)

                Section("Better Lyrics 状态") {
                    HStack {
                        Label("每日自动验证", systemImage: store.betterLyricsHealthy ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(store.betterLyricsHealthy ? palette.tertiary : palette.error)
                        Spacer()
                        Text(store.betterLyricsLastVerified.isEmpty ? "未验证" : store.betterLyricsLastVerified)
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                    }

                    Button {
                        Task { await store.runDailyBetterLyricsCheckIfOnline(force: true) }
                    } label: {
                        Label("立即验证 Better Lyrics", systemImage: "arrow.clockwise")
                            .foregroundStyle(palette.primary)
                    }
                }
                .listRowBackground(palette.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("歌词源选择")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func sourceSubtitle(_ source: LyricSource) -> String {
        switch source {
        case .auto: return "按 AMLL → 酷狗 KRC → Better Lyrics → Unison → LRCLIB → YouTube 自动优选"
        case .amll: return "逐字/高精度 TTML 歌词库"
        case .kugou: return "酷狗 KRC（XOR + Zlib 解码）"
        case .betterLyrics: return "Better Lyrics 同步源"
        case .unison: return "Unison / 网易云双语歌词"
        case .lrclib: return "开源社区同步 LRC 库"
        case .youtubeNative: return "YouTube Music 官方歌词"
        }
    }
}

// MARK: - 2. Lyric Timing Editor Sheet

struct LyricTimingEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    let track: Track
    let lyrics: LyricsData

    @State private var override: LyricTimingOverride = LyricTimingOverride()

    var body: some View {
        let palette = store.theme.palette

        NavigationStack {
            List {
                Section("全局时间轴偏移（-5000ms ~ +5000ms）") {
                    VStack(spacing: 12) {
                        HStack {
                            Text("当前偏移")
                                .font(.subheadline)
                                .foregroundStyle(palette.textSecondary)
                            Spacer()
                            Text("\(override.globalOffsetMs >= 0 ? "+" : "")\(override.globalOffsetMs) ms")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(palette.primary)
                        }

                        Slider(
                            value: Binding(
                                get: { Double(override.globalOffsetMs) },
                                set: { override.globalOffsetMs = Int($0.rounded()) }
                            ),
                            in: -5000...5000,
                            step: 50
                        )
                        .tint(palette.primary)

                        HStack(spacing: 8) {
                            quickStepButton("-500ms", delta: -500, palette: palette)
                            quickStepButton("-100ms", delta: -100, palette: palette)
                            Button("重置") {
                                override.globalOffsetMs = 0
                                override.lineOffsetsMs.removeAll()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.error)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(palette.surfaceVariant))
                            .buttonStyle(.plain)
                            quickStepButton("+100ms", delta: 100, palette: palette)
                            quickStepButton("+500ms", delta: 500, palette: palette)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(palette.surface)

                Section("逐行微调") {
                    ForEach(lyrics.lines.filter { !$0.isInterlude }) { line in
                        let lineDelta = override.lineOffsetsMs[line.id] ?? 0
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.text)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(2)
                                Text(
                                    "\(Formatters.duration(override.effectiveTime(for: line))) (\(lineDelta >= 0 ? "+" : "")\(lineDelta)ms)"
                                )
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Button {
                                override.lineOffsetsMs[line.id] = max(-5000, lineDelta - 100)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(palette.textPrimary)
                            }
                            .buttonStyle(.plain)

                            Button {
                                override.lineOffsetsMs[line.id] = min(5000, lineDelta + 100)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(palette.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowBackground(palette.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("歌词时间轴校准")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.updateTimingOverride(override, for: track.id)
                        store.showToast("已保存歌词时间轴偏移")
                        dismiss()
                    }
                }
            }
            .onAppear {
                override = store.currentTimingOverride
            }
        }
    }

    private func quickStepButton(_ label: String, delta: Int, palette: ThemePalette) -> some View {
        Button(label) {
            override.globalOffsetMs = max(-5000, min(5000, override.globalOffsetMs + delta))
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(palette.textPrimary)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Capsule().fill(palette.surfaceVariant))
        .buttonStyle(.plain)
    }
}

// MARK: - 3. Lyric Poster Generator Sheet

enum PosterTheme: String, CaseIterable, Identifiable {
    case midnightVinyl = "暗夜黑胶"
    case auroraGlass = "极光玻璃"
    case warmPaper = "暖调纸感"
    case emeraldGlow = "翡翠微光"
    case sunsetTape = "日落磁带"

    var id: String { rawValue }

    var gradientColors: [Color] {
        switch self {
        case .midnightVinyl: return [Color(hex: 0x16181F), Color(hex: 0x090A0D)]
        case .auroraGlass: return [Color(hex: 0x1A2A44), Color(hex: 0x0D1B2A), Color(hex: 0x1B4332)]
        case .warmPaper: return [Color(hex: 0xF5EFE6), Color(hex: 0xE8DFCA)]
        case .emeraldGlow: return [Color(hex: 0x0A2417), Color(hex: 0x123B26), Color(hex: 0x09120E)]
        case .sunsetTape: return [Color(hex: 0x3D1E2E), Color(hex: 0x8F3A4B), Color(hex: 0x2B192E)]
        }
    }

    var textColor: Color {
        self == .warmPaper ? Color(hex: 0x1F1B16) : .white
    }

    var secondaryTextColor: Color {
        self == .warmPaper ? Color(hex: 0x5C5346) : Color.white.opacity(0.72)
    }
}

struct LyricPosterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    let track: Track
    let lyrics: LyricsData

    @State private var selectedIds: [String] = []
    @State private var selectedTheme: PosterTheme = .midnightVinyl
    @State private var includeTranslation: Bool = true
    @State private var renderedImage: UIImage?
    @State private var showShareSheet: Bool = false

    private var selectableLines: [LyricLine] {
        lyrics.lines.filter { !$0.isInterlude }
    }

    private var chosenLines: [LyricLine] {
        selectableLines.filter { selectedIds.contains($0.id) }
    }

    var body: some View {
        let palette = store.theme.palette

        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    posterCardView
                        .padding(.horizontal, 16)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(PosterTheme.allCases) { theme in
                                let isSel = selectedTheme == theme
                                Button {
                                    selectedTheme = theme
                                } label: {
                                    Text(theme.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isSel ? palette.onPrimary : palette.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(isSel ? palette.primary : palette.surfaceVariant))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    Toggle("包含翻译歌词", isOn: $includeTranslation)
                        .padding(.horizontal, 16)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("选择 1 ~ 6 句歌词（已选 \(selectedIds.count)/6）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 16)

                        ForEach(selectableLines) { line in
                            let isPicked = selectedIds.contains(line.id)
                            Button {
                                toggleSelection(line.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isPicked ? palette.primary : palette.textSecondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(line.text)
                                            .font(.subheadline)
                                            .foregroundStyle(palette.textPrimary)
                                        if let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(.caption)
                                                .foregroundStyle(palette.textSecondary)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(isPicked ? palette.surfaceVariant.opacity(0.6) : Color.clear)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("歌词海报生成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        renderAndShare()
                    } label: {
                        Label("分享海报", systemImage: "square.and.arrow.up")
                    }
                    .disabled(chosenLines.isEmpty)
                }
            }
            .onAppear {
                if selectedIds.isEmpty {
                    selectedIds = Array(selectableLines.prefix(3).map(\.id))
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let img = renderedImage {
                    ActivityShareSheet(items: [img])
                }
            }
        }
    }

    private var posterCardView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ArtworkImage(urlString: track.artwork, trackId: track.id, cornerRadius: 10)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(selectedTheme.textColor)
                        .lineLimit(1)
                    Text(track.displayArtist)
                        .font(.caption)
                        .foregroundStyle(selectedTheme.secondaryTextColor)
                        .lineLimit(1)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(chosenLines) { line in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.text)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(selectedTheme.textColor)
                        if includeTranslation, let trans = line.translation, !trans.isEmpty {
                            Text(trans)
                                .font(.footnote)
                                .foregroundStyle(selectedTheme.secondaryTextColor)
                        }
                    }
                }
            }
            .padding(.vertical, 8)

            HStack {
                Image(systemName: "music.note")
                    .font(.caption2)
                Text("YTM Mobile Next")
                    .font(.caption2.weight(.semibold))
                Spacer()
                Text(lyrics.source)
                    .font(.caption2)
            }
            .foregroundStyle(selectedTheme.secondaryTextColor)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: selectedTheme.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(0.28), radius: 14, y: 6)
    }

    private func toggleSelection(_ id: String) {
        if let idx = selectedIds.firstIndex(of: id) {
            selectedIds.remove(at: idx)
        } else if selectedIds.count < 6 {
            selectedIds.append(id)
        } else {
            store.showToast("最多选择 6 句歌词")
        }
    }

    @MainActor
    private func renderAndShare() {
        let renderer = ImageRenderer(content: posterCardView.frame(width: 360))
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            renderedImage = uiImage
            showShareSheet = true
        } else {
            store.showToast("生成海报失败")
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 4. Lyrics Cache Manager View

struct LyricsCacheManagerView: View {
    @EnvironmentObject private var store: AppStore

    @State private var entries: [CachedLyricsEntry] = []
    @State private var searchText: String = ""
    @State private var showClearAllAlert: Bool = false

    private var filteredEntries: [CachedLyricsEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.source.lowercased().contains(q)
        }
    }

    var body: some View {
        let palette = store.theme.palette

        List {
            Section {
                HStack {
                    Label("已缓存歌词", systemImage: "text.quote")
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text("\(entries.count) 首 · \(Formatters.byteCount(store.offline.totalLyricsCacheBytes()))")
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary)
                }

                if !entries.isEmpty {
                    Button(role: .destructive) {
                        showClearAllAlert = true
                    } label: {
                        Label("清空全部歌词缓存", systemImage: "trash")
                    }
                }
            }
            .listRowBackground(palette.surface)

            Section("缓存列表") {
                if filteredEntries.isEmpty {
                    Text("暂无匹配的歌词缓存")
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary)
                } else {
                    ForEach(filteredEntries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text("\(entry.artist.isEmpty ? entry.trackId : entry.artist) · \(entry.source) · \(entry.lineCount) 行")
                                    .font(.caption)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(Formatters.byteCount(entry.byteSize))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.textSecondary)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.deleteCachedLyrics(trackId: entry.trackId)
                                reload()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listRowBackground(palette.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("歌词缓存管理")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索歌曲、艺人或歌词源")
        .onAppear { reload() }
        .alert("清空全部歌词缓存？", isPresented: $showClearAllAlert) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                store.clearAllCachedLyrics()
                reload()
            }
        }
    }

    private func reload() {
        entries = store.offline.listCachedLyrics()
    }
}
