import SwiftUI
import WebKit

struct LoginSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    var asGuestUntilMidnight: Bool = false
    var freshLogin: Bool = false

    @State private var isLoadingPage = true
    @State private var loadProgress: Double = 0
    @State private var didCaptureLogin = false
    @State private var triggerManualCheck = false
    @State private var triggerReload = false
    @State private var triggerBack = false
    @State private var canGoBack = false

    var body: some View {
        let palette = store.theme.palette
        NavigationStack {
            VStack(spacing: 0) {
                if isLoadingPage && loadProgress > 0 && loadProgress < 1 {
                    ProgressView(value: loadProgress)
                        .progressViewStyle(.linear)
                        .tint(palette.primary)
                }
                ZStack {
                    LoginWebView(
                        freshLogin: freshLogin || asGuestUntilMidnight,
                        isLoading: $isLoadingPage,
                        loadProgress: $loadProgress,
                        canGoBack: $canGoBack,
                        triggerManualCheck: $triggerManualCheck,
                        triggerReload: $triggerReload,
                        triggerBack: $triggerBack
                    ) { cookieHeader in
                        guard !didCaptureLogin else { return }
                        didCaptureLogin = true
                        Task { @MainActor in
                            await store.signIn(cookie: cookieHeader, asGuestUntilMidnight: asGuestUntilMidnight)
                            dismiss()
                        }
                    }

                    if isLoadingPage && loadProgress < 0.25 {
                        ProgressView("正在加载登录页面...")
                            .padding(16)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else if didCaptureLogin {
                        ProgressView("登录成功，正在自动同步...")
                            .padding(16)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            .navigationTitle(asGuestUntilMidnight ? "一次性访客登录" : "登录 YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if canGoBack {
                        Button {
                            triggerBack = true
                        } label: {
                            Image(systemName: "chevron.backward")
                        }
                    }
                    Button {
                        triggerReload = true
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button("完成") {
                        triggerManualCheck = true
                    }
                }
            }
            .background(palette.background)
        }
    }
}

struct LoginWebView: UIViewRepresentable {
    var freshLogin: Bool = false
    @Binding var isLoading: Bool
    @Binding var loadProgress: Double
    @Binding var canGoBack: Bool
    @Binding var triggerManualCheck: Bool
    @Binding var triggerReload: Bool
    @Binding var triggerBack: Bool
    let onCookiesCaptured: (String) -> Void

    static let startURL = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F")!
    static let freshStartURL = URL(string: "https://accounts.google.com/AccountChooser?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F")!
    static let musicHomeURL = URL(string: "https://music.youtube.com/")!

    static func isAllowedLoginNavigation(_ url: URL) -> Bool {
        if url.absoluteString == "about:blank" { return true }
        guard url.scheme?.lowercased() == "https",
              let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        guard !host.isEmpty else { return false }
        let allowed = [
            "google.com", "youtube.com", "youtu.be",
            "gstatic.com", "googleusercontent.com", "g.co", "recaptcha.net"
        ]
        if allowed.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
            return true
        }
        let labels = host.split(separator: ".").map(String.init)
        let isCC: (String) -> Bool = { $0.count == 2 && $0.allSatisfy { $0.isASCII && $0.isLowercase } }
        let n = labels.count
        if n >= 2 && labels[n - 2] == "google" && isCC(labels[n - 1]) { return true }
        if n >= 3 && labels[n - 3] == "google" && (labels[n - 2] == "co" || labels[n - 2] == "com") && isCC(labels[n - 1]) {
            return true
        }
        return false
    }

    @MainActor
    static func clearWebCookies() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        context.coordinator.observeProgress(of: webView)
        let targetURL = freshLogin ? Self.freshStartURL : Self.startURL
        if freshLogin {
            Task { @MainActor in
                await Self.clearWebCookies()
                webView.load(URLRequest(url: targetURL))
            }
        } else {
            webView.load(URLRequest(url: targetURL))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if triggerManualCheck {
            DispatchQueue.main.async {
                triggerManualCheck = false
                context.coordinator.inspectCookies(in: webView, forceEmit: true)
            }
        }
        if triggerReload {
            DispatchQueue.main.async {
                triggerReload = false
                if webView.url != nil {
                    webView.reload()
                } else {
                    webView.load(URLRequest(url: freshLogin ? Self.freshStartURL : Self.startURL))
                }
            }
        }
        if triggerBack {
            DispatchQueue.main.async {
                triggerBack = false
                if webView.canGoBack { webView.goBack() }
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let parent: LoginWebView
        private var captured = false
        private var pollTimer: Timer?
        private var progressObservation: NSKeyValueObservation?

        init(parent: LoginWebView) {
            self.parent = parent
        }

        deinit {
            pollTimer?.invalidate()
            progressObservation?.invalidate()
        }

        func observeProgress(of webView: WKWebView) {
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.parent.loadProgress = view.estimatedProgress
                    self?.parent.canGoBack = view.canGoBack
                }
            }
        }

        // Keep Google 2FA / verification target="_blank" popups inside the same WKWebView
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url, LoginWebView.isAllowedLoginNavigation(url) {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.targetFrame?.isMainFrame ?? true,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(LoginWebView.isAllowedLoginNavigation(url) ? .allow : .cancel)
        }

        private func startAutoCookiePoll(for webView: WKWebView) {
            guard !captured, pollTimer == nil else { return }
            pollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self, weak webView] timer in
                guard let self, let webView, !self.captured else {
                    timer.invalidate()
                    return
                }
                self.inspectCookies(in: webView, forceEmit: false)
            }
        }

        private func stopAutoCookiePoll() {
            pollTimer?.invalidate()
            pollTimer = nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                self.parent.canGoBack = webView.canGoBack
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.canGoBack = webView.canGoBack
            }
            let host = webView.url?.host?.lowercased() ?? ""
            if host == "www.youtube.com" || host == "m.youtube.com" {
                inspectCookies(in: webView, forceEmit: false)
                webView.load(URLRequest(url: LoginWebView.musicHomeURL))
                return
            }
            if host.contains("music.youtube.com") || host.contains("youtube.com") {
                inspectCookies(in: webView, forceEmit: false)
                startAutoCookiePoll(for: webView)
            } else {
                stopAutoCookiePoll()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            stopAutoCookiePoll()
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }

        func inspectCookies(in webView: WKWebView, forceEmit: Bool) {
            guard !captured else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.captured else { return }
                let ytCookies = cookies.filter { cookie in
                    let domain = cookie.domain.lowercased()
                    return domain.contains("youtube.com") || domain.contains("google.com")
                }
                let names = Set(ytCookies.map(\.name))
                let hasAuthCookie = names.contains("SAPISID")
                    || names.contains("__Secure-3PAPISID")
                    || names.contains("__Secure-1PAPISID")
                    || names.contains("SID")

                guard hasAuthCookie || (forceEmit && !ytCookies.isEmpty) else { return }

                // Deduplicate cookie names, preferring music.youtube.com / .youtube.com over generic google.com
                var chosen: [String: HTTPCookie] = [:]
                for cookie in ytCookies {
                    if let existing = chosen[cookie.name] {
                        let existingIsYT = existing.domain.lowercased().contains("youtube.com")
                        let candidateIsYT = cookie.domain.lowercased().contains("youtube.com")
                        if candidateIsYT && !existingIsYT {
                            chosen[cookie.name] = cookie
                        }
                    } else {
                        chosen[cookie.name] = cookie
                    }
                }

                let header = chosen.values
                    .sorted { $0.name < $1.name }
                    .map { "\($0.name)=\($0.value)" }
                    .joined(separator: "; ")

                guard !header.isEmpty else { return }
                self.captured = true
                DispatchQueue.main.async {
                    self.stopAutoCookiePoll()
                    self.parent.onCookiesCaptured(header)
                }
            }
        }
    }
}
