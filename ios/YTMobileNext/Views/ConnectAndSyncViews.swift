import SwiftUI

// MARK: - 1. LAN PC Remote Connect View

struct ConnectPCView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var connect: ConnectClient

    @State private var portText: String = "9863"
    @State private var subnetPrefix: String = "192.168.1."

    var body: some View {
        let palette = store.theme.palette

        List {
            Section("连接到电脑端 ytm-desk-next") {
                HStack {
                    Text("PC IP")
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 64, alignment: .leading)
                    TextField("例如 192.168.1.100", text: $connect.host)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                }

                HStack {
                    Text("端口")
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 64, alignment: .leading)
                    TextField("9863", text: $portText)
                        .keyboardType(.numberPad)
                        .onChange(of: portText) { newVal in
                            if let p = Int(newVal), p > 0, p <= 65535 {
                                connect.port = p
                            }
                        }
                }

                HStack {
                    Text("配对码")
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 64, alignment: .leading)
                    SecureField("可选配对 Token", text: $connect.token)
                }

                HStack {
                    Label(connect.statusMessage, systemImage: connect.isConnected ? "desktopcomputer" : "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(connect.isConnected ? palette.tertiary : palette.textSecondary)
                    Spacer()
                    Button(connect.isConnected ? "断开" : "连接") {
                        if connect.isConnected {
                            connect.disconnect()
                        } else {
                            Task { await connect.connect() }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(connect.isConnected ? palette.error : palette.primary)
                }
            }
            .listRowBackground(palette.surface)

            Section("局域网发现") {
                HStack {
                    TextField("网段前缀 192.168.1.", text: $subnetPrefix)
                    Button {
                        Task { await connect.scanLocalSubnet(prefix: subnetPrefix) }
                    } label: {
                        if connect.isScanning {
                            ProgressView().scaleEffect(0.85)
                        } else {
                            Label("扫描", systemImage: "dot.radiowaves.left.and.right")
                        }
                    }
                    .disabled(connect.isScanning)
                }

                ForEach(connect.discoveredHosts, id: \.self) { foundHost in
                    Button {
                        connect.host = foundHost
                        Task { await connect.connect() }
                    } label: {
                        Label(foundHost, systemImage: "desktopcomputer")
                            .foregroundStyle(palette.primary)
                    }
                }
            }
            .listRowBackground(palette.surface)

            if connect.isConnected {
                Section("远程播放控制") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(connect.remoteState.title.isEmpty ? "电脑端未在播放" : connect.remoteState.title)
                            .font(.headline)
                            .foregroundStyle(palette.textPrimary)
                        if !connect.remoteState.artist.isEmpty {
                            Text(connect.remoteState.artist)
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }

                    HStack(spacing: 24) {
                        Spacer()
                        Button {
                            Task { _ = await connect.sendCommand("previous") }
                        } label: {
                            Image(systemName: "backward.fill").font(.title2)
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { _ = await connect.sendCommand("togglePlayPause") }
                        } label: {
                            Image(systemName: connect.remoteState.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(palette.primary)
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { _ = await connect.sendCommand("next") }
                        } label: {
                            Image(systemName: "forward.fill").font(.title2)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.vertical, 6)

                    if let current = store.currentTrack {
                        Button {
                            Task {
                                let ok = await connect.sendTrackToPC(current)
                                store.showToast(ok ? "已投送到 PC 播放：\(current.title)" : "投送失败")
                            }
                        } label: {
                            Label("投送当前歌曲到 PC：\(current.title)", systemImage: "airplayaudio")
                                .foregroundStyle(palette.primary)
                        }
                    }
                }
                .listRowBackground(palette.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("PC 局域网遥控")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            portText = String(connect.port)
        }
    }
}

// MARK: - 2. Listen Together Room View

struct ListenTogetherView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var client: ListenTogetherClient

    @State private var roomCodeInput: String = ""
    @State private var chatInput: String = ""

    var body: some View {
        let palette = store.theme.palette

        ZStack(alignment: .bottomTrailing) {
            List {
                Section("同步服务器与昵称") {
                    TextField("同步服务地址（如 http://192.168.1.100:9863）", text: $client.serverURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                    TextField("我的昵称", text: $client.displayName)
                }
                .listRowBackground(palette.surface)

                Section("一起听房间") {
                    HStack {
                        Label(client.statusText, systemImage: client.isInRoom ? "person.2.wave.2.fill" : "person.2")
                            .foregroundStyle(client.isInRoom ? palette.tertiary : palette.textSecondary)
                    }

                    if client.isInRoom {
                        HStack {
                            Text("房间号")
                                .foregroundStyle(palette.textSecondary)
                            Spacer()
                            Text(client.roomState.roomCode)
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(palette.primary)
                        }

                        if !client.roomState.trackTitle.isEmpty {
                            HStack {
                                Text("当前同步曲目")
                                    .foregroundStyle(palette.textSecondary)
                                Spacer()
                                Text(client.roomState.trackTitle)
                                    .font(.caption)
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                            }
                        }

                        Button(role: .destructive) {
                            client.leaveRoom()
                        } label: {
                            Label("离开房间", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } else {
                        Button {
                            Task {
                                await client.hostRoom(
                                    currentTrack: store.currentTrack,
                                    position: store.position,
                                    isPlaying: store.isPlaying
                                )
                            }
                        } label: {
                            Label("创建并主持房间", systemImage: "plus.circle.fill")
                                .foregroundStyle(palette.primary)
                        }

                        HStack {
                            TextField("输入 6 位房间号", text: $roomCodeInput)
                                .keyboardType(.numberPad)
                            Button("加入") {
                                Task { await client.joinRoom(code: roomCodeInput) }
                            }
                            .disabled(roomCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .listRowBackground(palette.surface)

                if client.isInRoom {
                    Section(store.t("lt.reactions")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(ListenTogetherReaction.allCases) { reaction in
                                    Button {
                                        Task { await client.sendReaction(reaction) }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: reaction.symbolName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(palette.primary)
                                            Text(reaction.label)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(palette.textPrimary)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            Capsule().fill(palette.surfaceVariant)
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(palette.outline.opacity(0.5), lineWidth: 0.6)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .listRowBackground(palette.surface)

                    Section(store.t("lt.chat_section")) {
                        if client.chatMessages.isEmpty {
                            Text(store.t("lt.chat_empty"))
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                        } else {
                            ForEach(client.chatMessages.suffix(25)) { msg in
                                HStack(alignment: .top, spacing: 8) {
                                    if msg.isReaction, let sym = msg.reactionSymbol {
                                        Image(systemName: sym)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.primary)
                                            .frame(width: 22)
                                    } else {
                                        Image(systemName: "bubble.left.fill")
                                            .font(.caption)
                                            .foregroundStyle(palette.textSecondary)
                                            .frame(width: 22)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(msg.sender)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.primary)
                                            Spacer()
                                            Text(Date(timeIntervalSince1970: msg.timestamp), style: .time)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(palette.textSecondary)
                                        }
                                        Text(msg.text)
                                            .font(.subheadline)
                                            .foregroundStyle(palette.textPrimary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        HStack(spacing: 10) {
                            TextField(store.t("lt.chat_placeholder"), text: $chatInput)
                                .submitLabel(.send)
                                .onSubmit {
                                    sendCurrentChat()
                                }
                            Button {
                                sendCurrentChat()
                            } label: {
                                Image(systemName: "paperplane.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(
                                        chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            ? palette.textSecondary
                                            : palette.primary
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .listRowBackground(palette.surface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())

            if !client.activeReactionBursts.isEmpty {
                VStack(alignment: .trailing, spacing: 8) {
                    ForEach(client.activeReactionBursts) { burst in
                        HStack(spacing: 6) {
                            Image(systemName: burst.symbolName)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(palette.primary)
                            Text(burst.sender)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.textPrimary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.outline.opacity(0.6), lineWidth: 0.7))
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.6).combined(with: .opacity).combined(with: .move(edge: .bottom)),
                            removal: .opacity.combined(with: .move(edge: .top))
                        ))
                    }
                }
                .padding(.trailing, 18)
                .padding(.bottom, 24)
                .allowsHitTesting(false)
                .animation(.spring(response: 0.35, dampingFraction: 0.72), value: client.activeReactionBursts)
            }
        }
        .navigationTitle("一起听 (Listen Together)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sendCurrentChat() {
        let text = chatInput
        chatInput = ""
        Task { await client.sendChatMessage(text) }
    }
}

// MARK: - 3. Scrobble Settings View

struct ScrobbleSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var scrobble: ScrobbleManager

    var body: some View {
        let palette = store.theme.palette

        List {
            Section("Last.fm Scrobble") {
                Toggle("启用 Last.fm 自动记录", isOn: $scrobble.config.lastFmEnabled)
                TextField("API Key", text: $scrobble.config.lastFmApiKey)
                    .autocorrectionDisabled()
                SecureField("API Secret", text: $scrobble.config.lastFmApiSecret)
                SecureField("Session Key (sk)", text: $scrobble.config.lastFmSessionKey)
            }
            .listRowBackground(palette.surface)

            Section("ListenBrainz") {
                Toggle("启用 ListenBrainz 自动记录", isOn: $scrobble.config.listenBrainzEnabled)
                SecureField("User Token", text: $scrobble.config.listenBrainzToken)
            }
            .listRowBackground(palette.surface)

            Section("状态") {
                HStack {
                    Label("最近上报", systemImage: "waveform.badge.mic")
                    Spacer()
                    Text(scrobble.lastScrobbleStatus)
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }

                if let current = store.currentTrack {
                    Button {
                        Task {
                            await scrobble.scrobbleIfEligible(track: current, playedSeconds: 60, duration: 180)
                            store.showToast("已触发上报当前歌曲")
                        }
                    } label: {
                        Label("立即测试上报：\(current.title)", systemImage: "paperplane.fill")
                            .foregroundStyle(palette.primary)
                    }
                }
            }
            .listRowBackground(palette.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Last.fm / ListenBrainz")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. Proxy Settings View

struct ProxySettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var enabled: Bool = false
    @State private var type: ProxyType = .http
    @State private var host: String = ""
    @State private var portText: String = "7890"

    var body: some View {
        let palette = store.theme.palette

        List {
            Section("网络代理配置") {
                Toggle("启用代理", isOn: $enabled)

                Picker("代理协议", selection: $type) {
                    ForEach(ProxyType.allCases) { pType in
                        Text(pType.displayName).tag(pType)
                    }
                }

                TextField("主机地址（如 127.0.0.1 或局域网 IP）", text: $host)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()

                TextField("端口（如 7890）", text: $portText)
                    .keyboardType(.numberPad)

                Button {
                    let parsedPort = Int(portText) ?? 7890
                    let cfg = ProxyConfig(enabled: enabled, type: type, host: host, port: parsedPort)
                    store.applyProxyConfig(cfg)
                } label: {
                    Label("保存并应用代理", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(palette.primary)
                }
            }
            .listRowBackground(palette.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("代理配置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            enabled = store.proxyConfig.enabled
            type = store.proxyConfig.type
            host = store.proxyConfig.host
            portText = String(store.proxyConfig.port)
        }
    }
}
