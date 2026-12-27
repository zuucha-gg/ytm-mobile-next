import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var showLoginSheet = false
    @State private var loginAsGuest = false
    @State private var showLogoutAlert = false
    @State private var showClearDownloadsAlert = false
    @State private var showAudioEffectsSheet = false
    @State private var showBackupExporter = false
    @State private var showBackupImporter = false
    @State private var backupDocument: AppBackupDocument?

    private let smartCapOptions: [Int] = [50, 100, 200, 500]

    var body: some View {
        let palette = store.theme.palette

        NavigationStack {
            List {
                accountSection(palette: palette)
                languageSection(palette: palette)
                audioSection(palette: palette)
                offlineSection(palette: palette)
                lyricsSection(palette: palette)
                connectAndToolsSection(palette: palette)
                backupAndProxySection(palette: palette)
                themeSection(palette: palette)
                aboutSection(palette: palette)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle(store.t("tab.settings"))
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 88)
            }
            .sheet(isPresented: $showLoginSheet) {
                LoginSheetView(asGuestUntilMidnight: loginAsGuest)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showAudioEffectsSheet) {
                AudioEffectsSheet(effects: store.effects)
                    .environmentObject(store)
            }
            .fileExporter(
                isPresented: $showBackupExporter,
                document: backupDocument,
                contentType: .json,
                defaultFilename: "ytm-mobile-next-backup"
            ) { result in
                switch result {
                case .success:
                    store.showToast("备份 JSON 已导出")
                case .failure(let error):
                    store.showToast("导出失败：\(error.localizedDescription)")
                }
            }
            .fileImporter(
                isPresented: $showBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        try store.restoreBackup(from: data)
                    } catch {
                        store.showToast("恢复备份失败：\(error.localizedDescription)")
                    }
                case .failure(let error):
                    store.showToast("导入失败：\(error.localizedDescription)")
                }
            }
            .alert("确认退出登录？", isPresented: $showLogoutAlert) {
                Button("取消", role: .cancel) {}
                Button("退出登录", role: .destructive) {
                    Task {
                        await LoginWebView.clearWebCookies()
                        await store.signOut()
                    }
                }
            } message: {
                Text("退出账号后，已下载的离线歌曲、本地收藏与最近播放记录都会完整保留。")
            }
            .alert("清空全部离线缓存？", isPresented: $showClearDownloadsAlert) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    store.clearAllDownloads()
                }
            } message: {
                Text("将删除所有本地音频、封面和歌词缓存，释放 \(Formatters.byteCount(store.totalOfflineBytes())) 空间。")
            }
        }
    }

    private func accountSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.account")) {
            HStack(spacing: 12) {
                ArtworkImage(
                    urlString: store.accountProfile.avatar,
                    cornerRadius: 24,
                    fallbackSymbol: store.signedIn ? "person.crop.circle.fill" : "person.crop.circle"
                )
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(store.signedIn ? (store.accountProfile.name.isEmpty ? "已登录账号" : store.accountProfile.name) : "未登录（游客浏览）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                        if store.isGuestSession {
                            Text("访客")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.onPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.primary))
                        }
                    }

                    if store.isGuestSession, let expiry = store.guestExpiresAt {
                        Text("将于 \(expiry.formatted(date: .omitted, time: .shortened)) 零点自动退出")
                            .font(.caption)
                            .foregroundStyle(palette.tertiary)
                    } else {
                        Text(store.signedIn ? (store.accountProfile.handle.isEmpty ? "已同步个人歌单与推荐" : store.accountProfile.handle) : "登录后可同步个人歌单与收藏")
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
            }
            .padding(.vertical, 4)

            if store.signedIn {
                Button {
                    Task {
                        await LoginWebView.clearWebCookies()
                        await store.signOut()
                        loginAsGuest = false
                        showLoginSheet = true
                    }
                } label: {
                    Label("切换账号", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(palette.primary)
                }

                Button(role: .destructive) {
                    showLogoutAlert = true
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                Button {
                    loginAsGuest = false
                    showLoginSheet = true
                } label: {
                    Label("登录 YouTube Music", systemImage: "person.badge.plus")
                        .foregroundStyle(palette.primary)
                }

                Button {
                    loginAsGuest = true
                    showLoginSheet = true
                } label: {
                    Label(store.t("guest.login"), systemImage: "clock.badge.checkmark")
                        .foregroundStyle(palette.tertiary)
                }
            }
        }
        .listRowBackground(palette.surface)
    }

    private func languageSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.language")) {
            Picker(selection: $store.language) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.nativeName).tag(lang)
                }
            } label: {
                Label("应用语言（6 种语言）", systemImage: "globe")
                    .foregroundStyle(palette.textPrimary)
            }
        }
        .listRowBackground(palette.surface)
    }

    private func audioSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.audio")) {
            Button {
                showAudioEffectsSheet = true
            } label: {
                HStack {
                    Label("10 段均衡器、AutoEQ、倍速与定时", systemImage: "slider.horizontal.3")
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(store.effects.eqState.enabled ? store.effects.eqState.preset.displayName : "原声")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            HStack {
                Label("睡眠定时 / 闹钟", systemImage: "moon.zzz")
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text(
                    store.effects.sleepTimerMode != .off
                        ? store.effects.sleepTimerMode.displayName
                        : (store.effects.alarmConfig.enabled ? "闹钟 \(store.effects.alarmConfig.formattedTime)" : "未开启")
                )
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
            }
        }
        .listRowBackground(palette.surface)
    }

    private func offlineSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.offline")) {
            Toggle(
                isOn: Binding(
                    get: { store.manualOfflineMode },
                    set: { store.setManualOfflineMode($0) }
                )
            ) {
                Label("手动离线模式", systemImage: "airplane")
                    .foregroundStyle(palette.textPrimary)
            }

            Toggle(
                isOn: Binding(
                    get: { store.offline.smartDownloadsEnabled },
                    set: { enabled in
                        store.offline.smartDownloadsEnabled = enabled
                        if enabled {
                            store.triggerSmartDownloadsIfEligible()
                        }
                    }
                )
            ) {
                Label(store.t("smart.downloads"), systemImage: "sparkles.rectangle.stack")
                    .foregroundStyle(palette.textPrimary)
            }

            if store.offline.smartDownloadsEnabled {
                Picker("智能缓存上限", selection: Binding(
                    get: { store.offline.smartDownloadsCap },
                    set: { store.offline.smartDownloadsCap = $0 }
                )) {
                    ForEach(smartCapOptions, id: \.self) { cap in
                        Text("\(cap) 首").tag(cap)
                    }
                }
            }

            HStack {
                Label("当前网络状态", systemImage: store.isOffline ? "wifi.slash" : "wifi")
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text(store.isOffline ? "离线" : (store.isWeakNetwork ? "弱网低码率" : "正常"))
                    .font(.subheadline)
                    .foregroundStyle(store.isOffline ? palette.error : palette.tertiary)
            }

            HStack {
                Label("已下载歌曲", systemImage: "arrow.down.circle")
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("\(store.downloadedIds.count) 首 · \(Formatters.byteCount(store.totalOfflineBytes()))")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
            }

            if !store.downloadedIds.isEmpty {
                Button(role: .destructive) {
                    showClearDownloadsAlert = true
                } label: {
                    Label("清空全部离线缓存", systemImage: "trash")
                }
            }
        }
        .listRowBackground(palette.surface)
    }

    private func lyricsSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.lyrics")) {
            Toggle(isOn: $store.showTranslation) {
                Label("显示双语歌词翻译", systemImage: "character.book.closed")
                    .foregroundStyle(palette.textPrimary)
            }

            Toggle(isOn: $store.showRomaji) {
                Label(store.t("lyrics.romaji"), systemImage: "character.ja")
                    .foregroundStyle(palette.textPrimary)
            }

            NavigationLink {
                LyricsCacheManagerView()
            } label: {
                Label(store.t("lyrics.cache"), systemImage: "folder.badge.gearshape")
                    .foregroundStyle(palette.textPrimary)
            }

            Button {
                Task { await store.runDailyBetterLyricsCheckIfOnline(force: true) }
            } label: {
                HStack {
                    Label("Better Lyrics 每日验证", systemImage: store.betterLyricsHealthy ? "checkmark.shield" : "exclamationmark.triangle")
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(store.betterLyricsLastVerified.isEmpty ? "点击验证" : store.betterLyricsLastVerified)
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            }
            .buttonStyle(.plain)
        }
        .listRowBackground(palette.surface)
    }

    private func connectAndToolsSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.connect")) {
            NavigationLink {
                ConnectPCView(connect: store.connect)
            } label: {
                Label("PC 局域网遥控 (ytm-desk-next)", systemImage: "desktopcomputer")
                    .foregroundStyle(palette.textPrimary)
            }

            NavigationLink {
                ListenTogetherView(client: store.listenTogether)
            } label: {
                Label("一起听房间 (Listen Together)", systemImage: "person.2.wave.2")
                    .foregroundStyle(palette.textPrimary)
            }

            NavigationLink {
                ScrobbleSettingsView(scrobble: store.scrobble)
            } label: {
                Label("Last.fm / ListenBrainz Scrobble", systemImage: "waveform.badge.mic")
                    .foregroundStyle(palette.textPrimary)
            }

            NavigationLink {
                DiscordSettingsView(discord: store.discordRPC)
            } label: {
                HStack {
                    Label(store.t("nav.discord_rpc"), systemImage: "gamecontroller")
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    if store.discordRPC.enabled {
                        Text(store.discordRPC.statusText)
                            .font(.caption)
                            .foregroundStyle(store.discordRPC.isConnected ? palette.tertiary : palette.textSecondary)
                            .lineLimit(1)
                    }
                }
            }

            NavigationLink {
                ListeningRecapView()
            } label: {
                Label(store.t("nav.recap"), systemImage: "chart.bar.xaxis")
                    .foregroundStyle(palette.textPrimary)
            }

            NavigationLink {
                ExternalPlaylistImportView()
            } label: {
                Label(store.t("nav.import"), systemImage: "square.and.arrow.down")
                    .foregroundStyle(palette.textPrimary)
            }
        }
        .listRowBackground(palette.surface)
    }

    private func backupAndProxySection(palette: ThemePalette) -> some View {
        Section(store.t("settings.backup")) {
            Button {
                backupDocument = AppBackupDocument(payload: store.makeBackupPayload())
                showBackupExporter = true
            } label: {
                Label("导出 JSON 备份（歌单/收藏/EQ/设置）", systemImage: "square.and.arrow.up")
                    .foregroundStyle(palette.primary)
            }

            Button {
                showBackupImporter = true
            } label: {
                Label("从 JSON 备份恢复", systemImage: "square.and.arrow.down")
                    .foregroundStyle(palette.textPrimary)
            }

            NavigationLink {
                ProxySettingsView()
            } label: {
                HStack {
                    Label("代理配置 (HTTP / SOCKS5)", systemImage: "network")
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(store.proxyConfig.isValid ? "\(store.proxyConfig.host):\(store.proxyConfig.port)" : "未启用")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
        .listRowBackground(palette.surface)
    }

    private func themeSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.theme")) {
            ForEach(ThemeStyle.allCases) { style in
                let p = style.palette
                let isSelected = store.theme == style
                Button {
                    store.setTheme(style)
                } label: {
                    HStack(spacing: 12) {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(p.background)
                                .overlay(Circle().strokeBorder(p.outline, lineWidth: 1))
                                .frame(width: 18, height: 18)
                            Circle()
                                .fill(p.primary)
                                .frame(width: 18, height: 18)
                            Circle()
                                .fill(p.tertiary)
                                .frame(width: 18, height: 18)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.paletteName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.textPrimary)
                            Text(style.paletteSubtitle)
                                .font(.caption2)
                                .foregroundStyle(palette.textSecondary)
                        }

                        Spacer()

                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(palette.primary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listRowBackground(palette.surface)
    }

    private func aboutSection(palette: ThemePalette) -> some View {
        Section(store.t("settings.about")) {
            HStack {
                Label("应用名称", systemImage: "music.note.house")
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("YTM Mobile Next")
                    .foregroundStyle(palette.textSecondary)
            }

            HStack {
                Label("版本", systemImage: "info.circle")
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("1.1.7 (iOS Full Parity)")
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .listRowBackground(palette.surface)
    }
}
