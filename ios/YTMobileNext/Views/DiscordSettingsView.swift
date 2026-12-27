import SwiftUI
import WebKit

// MARK: - Discord Rich Presence Settings View

struct DiscordSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var discord: DiscordRPCManager

    @State private var showLoginSheet = false
    @State private var showManualTokenSheet = false
    @State private var manualTokenInput = ""

    var body: some View {
        let palette = store.theme.palette

        List {
            Section {
                Toggle(isOn: $discord.enabled) {
                    Label("手机独立 Discord 状态（无需电脑）", systemImage: "gamecontroller")
                        .foregroundStyle(palette.textPrimary)
                }
                .tint(palette.primary)

                HStack(spacing: 10) {
                    Text("连接状态")
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    statusBadge(palette: palette)
                }

                if let err = discord.lastError, !err.isEmpty {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.error)
                }
            } footer: {
                Text("通过手机直连 Discord Gateway (wss://gateway.discord.gg) 同步正在播放状态，无需开启电脑，且独立于 YouTube Music 登录状态（访客模式也可用）。Token 仅保存在本机 iOS Keychain 中，不会被导出到 JSON 备份。")
                    .foregroundStyle(palette.textSecondary)
            }
            .listRowBackground(palette.surface)

            Section("Discord 账号与 Token") {
                HStack {
                    Label("当前 Token", systemImage: discord.hasToken ? "checkmark.shield.fill" : "key.slash")
                        .foregroundStyle(discord.hasToken ? palette.tertiary : palette.textSecondary)
                    Spacer()
                    Text(discord.maskedTokenPreview)
                        .font(.caption.monospaced())
                        .foregroundStyle(palette.textSecondary)
                }

                Button {
                    showLoginSheet = true
                } label: {
                    Label("登录 Discord 获取 Token", systemImage: "person.badge.key.fill")
                        .foregroundStyle(palette.primary)
                }

                Button {
                    manualTokenInput = ""
                    showManualTokenSheet = true
                } label: {
                    Label("手动粘贴 Token", systemImage: "key.fill")
                        .foregroundStyle(palette.textPrimary)
                }

                Button(role: .destructive) {
                    discord.clearToken()
                    store.showToast("已清除 Discord Token")
                } label: {
                    Label("清除 Token", systemImage: "trash")
                }
                .disabled(!discord.hasToken)
            }
            .listRowBackground(palette.surface)

            Section {
                Toggle(isOn: $discord.showCover) {
                    Label("显示专辑封面", systemImage: "photo")
                        .foregroundStyle(palette.textPrimary)
                }
                .tint(palette.primary)
                .disabled(discord.hideDetails)

                Toggle(isOn: $discord.showProgress) {
                    Label("显示播放进度条", systemImage: "timer")
                        .foregroundStyle(palette.textPrimary)
                }
                .tint(palette.primary)
                .disabled(discord.hideDetails)

                Toggle(isOn: $discord.hideDetails) {
                    Label("隐藏歌曲详情", systemImage: "eye.slash")
                        .foregroundStyle(palette.textPrimary)
                }
                .tint(palette.primary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("第一行模板 (Details)")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                    TextField("{title}", text: $discord.line1)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(discord.hideDetails)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("第二行模板 (State)")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                    TextField("{artist}", text: $discord.line2)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(discord.hideDetails)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("第三行模板 (封面提示文字)")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                    TextField("{album}", text: $discord.line3)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(discord.hideDetails)
                }

                Button {
                    discord.resetTemplates()
                    store.showToast("已恢复默认显示模板")
                } label: {
                    Label("恢复默认模板", systemImage: "arrow.counterclockwise")
                        .foregroundStyle(palette.textSecondary)
                }
            } header: {
                Text("展示自定义")
            } footer: {
                Text("可用占位符：{title}（曲名）、{artist}（艺人）、{album}（专辑/来源）。开启“隐藏歌曲详情”后仅显示正在使用 YouTube Music。")
                    .foregroundStyle(palette.textSecondary)
            }
            .listRowBackground(palette.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(store.t("nav.discord_rpc"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLoginSheet) {
            DiscordLoginSheet { capturedToken in
                discord.setToken(capturedToken)
                if !discord.enabled {
                    discord.enabled = true
                }
                store.showToast("已获取并保存 Discord Token")
            }
        }
        .sheet(isPresented: $showManualTokenSheet) {
            manualTokenSheet(palette: palette)
        }
    }

    @ViewBuilder
    private func statusBadge(palette: ThemePalette) -> some View {
        let accent: Color = {
            if discord.isConnected {
                return palette.tertiary
            }
            if discord.lastError != nil {
                return palette.error
            }
            return palette.textSecondary
        }()

        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 7, height: 7)
            Text(discord.statusText)
                .font(.caption.weight(.medium))
                .foregroundStyle(accent)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(accent.opacity(0.14), in: Capsule())
    }

    private func manualTokenSheet(palette: ThemePalette) -> some View {
        NavigationStack {
            List {
                Section {
                    SecureField("粘贴 Discord User Token", text: $manualTokenInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("手动输入 Token")
                } footer: {
                    Text("Token 将加密存储在 iOS Keychain 中，仅用于直连 Discord Gateway 同步播放状态。")
                        .foregroundStyle(palette.textSecondary)
                }
                .listRowBackground(palette.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("手动粘贴 Token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        showManualTokenSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleaned = manualTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        discord.setToken(cleaned)
                        if !discord.enabled {
                            discord.enabled = true
                        }
                        showManualTokenSheet = false
                        store.showToast("已保存 Discord Token")
                    }
                    .disabled(manualTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Discord WebView Login Sheet

struct DiscordLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    let onTokenCaptured: (String) -> Void

    @State private var isLoadingPage = true
    @State private var didCaptureToken = false
    @State private var triggerManualCheck = false

    var body: some View {
        let palette = store.theme.palette

        NavigationStack {
            ZStack {
                DiscordLoginWebView(
                    isLoading: $isLoadingPage,
                    triggerManualCheck: $triggerManualCheck
                ) { token in
                    guard !didCaptureToken else { return }
                    didCaptureToken = true
                    onTokenCaptured(token)
                    dismiss()
                }

                if isLoadingPage {
                    ProgressView("正在加载 Discord 登录页...")
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if didCaptureToken {
                    ProgressView("已检测到登录，正在保存 Token...")
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .navigationTitle("登录 Discord")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("检测 Token") {
                        triggerManualCheck = true
                    }
                }
            }
            .background(palette.background)
        }
    }
}

struct DiscordLoginWebView: UIViewRepresentable {
    @Binding var isLoading: Bool
    @Binding var triggerManualCheck: Bool
    let onTokenCaptured: (String) -> Void

    private static let loginURL = URL(string: "https://discord.com/login")!

    private static let extractTokenJS = """
    (function() {
        try {
            var iframe = document.createElement('iframe');
            iframe.style.display = 'none';
            document.body.appendChild(iframe);
            var storage = iframe.contentWindow && iframe.contentWindow.localStorage;
            var raw = storage ? storage.token : null;
            iframe.remove();
            if (!raw) { return ''; }
            try {
                var parsed = JSON.parse(raw);
                return typeof parsed === 'string' ? parsed : '';
            } catch (e) {
                return String(raw).replace(/^"|"$/g, '');
            }
        } catch (e) {
            return '';
        }
    })();
    """

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if triggerManualCheck {
            DispatchQueue.main.async {
                triggerManualCheck = false
                context.coordinator.inspectToken(in: webView)
            }
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
        uiView.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let parent: DiscordLoginWebView
        private var captured = false
        private var pollTimer: Timer?

        init(parent: DiscordLoginWebView) {
            self.parent = parent
        }

        deinit {
            pollTimer?.invalidate()
        }

        func stopPolling() {
            pollTimer?.invalidate()
            pollTimer = nil
        }

        private func startAutoPoll(for webView: WKWebView) {
            guard !captured, pollTimer == nil else { return }
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self, weak webView] timer in
                guard let self, let webView, !self.captured else {
                    timer.invalidate()
                    return
                }
                self.inspectToken(in: webView)
            }
        }

        func inspectToken(in webView: WKWebView) {
            guard !captured else { return }
            webView.evaluateJavaScript(DiscordLoginWebView.extractTokenJS) { [weak self] result, _ in
                guard let self, !self.captured else { return }
                guard let token = result as? String else { return }
                let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count >= 20 else { return }
                self.captured = true
                self.stopPolling()
                DispatchQueue.main.async {
                    self.parent.onTokenCaptured(trimmed)
                }
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
            startAutoPoll(for: webView)
            inspectToken(in: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }
    }
}
