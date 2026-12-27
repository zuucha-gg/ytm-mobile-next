import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case zhHans = "zh-CN"
    case zhHant = "zh-TW"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case ms = "ms"

    public var id: String { rawValue }

    public var nativeName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .ms: return "Bahasa Melayu"
        }
    }

    public var translationTargetCode: String {
        switch self {
        case .zhHans: return "zh-Hans"
        case .zhHant: return "zh-Hant"
        case .en: return "en"
        case .ja: return "ja"
        case .ko: return "ko"
        case .ms: return "ms"
        }
    }

    public var googleTranslateCode: String {
        switch self {
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .en: return "en"
        case .ja: return "ja"
        case .ko: return "ko"
        case .ms: return "ms"
        }
    }
}

public enum L10n {
    public static func t(_ key: String, lang: AppLanguage) -> String {
        if let entry = table[key], let value = entry[lang] {
            return value
        }
        if let fallback = table[key]?[.zhHans] {
            return fallback
        }
        return key
    }

    private static let table: [String: [AppLanguage: String]] = [
        "tab.home": [
            .zhHans: "首页", .zhHant: "首頁", .en: "Home", .ja: "ホーム", .ko: "홈", .ms: "Utama"
        ],
        "tab.search": [
            .zhHans: "搜索", .zhHant: "搜尋", .en: "Search", .ja: "検索", .ko: "검색", .ms: "Cari"
        ],
        "tab.library": [
            .zhHans: "音乐库", .zhHant: "音樂庫", .en: "Library", .ja: "ライブラリ", .ko: "보관함", .ms: "Pustaka"
        ],
        "tab.queue": [
            .zhHans: "队列", .zhHant: "佇列", .en: "Queue", .ja: "キュー", .ko: "재생목록", .ms: "Barisan"
        ],
        "tab.settings": [
            .zhHans: "设置", .zhHant: "設定", .en: "Settings", .ja: "設定", .ko: "설정", .ms: "Tetapan"
        ],
        "nav.explore": [
            .zhHans: "探索", .zhHant: "探索", .en: "Explore", .ja: "探索", .ko: "둘러보기", .ms: "Teroka"
        ],
        "nav.recap": [
            .zhHans: "听歌报告", .zhHant: "聽歌報告", .en: "Listening Recap", .ja: "再生リキャップ", .ko: "청취 리캡", .ms: "Ringkasan"
        ],
        "nav.import": [
            .zhHans: "导入外部歌单", .zhHant: "匯入外部歌單", .en: "Import Playlist", .ja: "プレイリスト読込", .ko: "재생목록 가져오기", .ms: "Import Senarai"
        ],
        "settings.account": [
            .zhHans: "账号与访客模式", .zhHant: "帳號與訪客模式", .en: "Account & Guest Mode", .ja: "アカウントとゲスト", .ko: "계정 및 게스트 모드", .ms: "Akaun & Mod Tetamu"
        ],
        "settings.language": [
            .zhHans: "界面语言", .zhHant: "介面語言", .en: "Language", .ja: "表示言語", .ko: "언어", .ms: "Bahasa"
        ],
        "settings.audio": [
            .zhHans: "音效、均衡器与定时", .zhHant: "音效、等化器與定時", .en: "Audio, EQ & Timers", .ja: "オーディオ・EQ・タイマー", .ko: "오디오, EQ 및 타이머", .ms: "Audio, EQ & Pemasa"
        ],
        "settings.offline": [
            .zhHans: "网络与离线缓存", .zhHant: "網路與離線快取", .en: "Network & Offline", .ja: "ネットワークとオフライン", .ko: "네트워크 및 오프라인", .ms: "Rangkaian & Luar Talian"
        ],
        "settings.lyrics": [
            .zhHans: "歌词与翻译", .zhHant: "歌詞與翻譯", .en: "Lyrics & Translation", .ja: "歌詞と翻訳", .ko: "가사 및 번역", .ms: "Lirik & Terjemahan"
        ],
        "settings.connect": [
            .zhHans: "互联与同步", .zhHant: "互聯與同步", .en: "Connect & Sync", .ja: "連携と同期", .ko: "연결 및 동기화", .ms: "Sambung & Segerak"
        ],
        "settings.backup": [
            .zhHans: "备份、恢复与代理", .zhHant: "備份、還原與代理", .en: "Backup, Restore & Proxy", .ja: "バックアップとプロキシ", .ko: "백업, 복원 및 프록시", .ms: "Sandaran & Proksi"
        ],
        "settings.theme": [
            .zhHans: "外观主题", .zhHant: "外觀主題", .en: "Appearance", .ja: "外観テーマ", .ko: "테마", .ms: "Tema"
        ],
        "settings.about": [
            .zhHans: "关于", .zhHant: "關於", .en: "About", .ja: "アプリについて", .ko: "정보", .ms: "Perihal"
        ],
        "guest.login": [
            .zhHans: "一次性访客登录（零点自动退出）",
            .zhHant: "一次性訪客登入（零點自動登出）",
            .en: "One-Time Guest Login (Auto Sign-Out at Midnight)",
            .ja: "一時ゲストログイン（午前0時に自動ログアウト）",
            .ko: "일회용 게스트 로그인 (자정 자동 로그아웃)",
            .ms: "Log Masuk Tetamu Sekali (Log Keluar Tengah Malam)"
        ],
        "lyrics.romaji": [
            .zhHans: "显示日语罗马音（离线）",
            .zhHant: "顯示日語羅馬音（離線）",
            .en: "Show Japanese Romaji (Offline)",
            .ja: "日本語ローマ字表示（オフライン）",
            .ko: "일본어 로마자 표시 (오프라인)",
            .ms: "Papar Romaji Jepun (Luar Talian)"
        ],
        "lyrics.cache": [
            .zhHans: "歌词缓存管理",
            .zhHant: "歌詞快取管理",
            .en: "Lyrics Cache Manager",
            .ja: "歌詞キャッシュ管理",
            .ko: "가사 캐시 관리",
            .ms: "Pengurus Cache Lirik"
        ],
        "smart.downloads": [
            .zhHans: "智能下载（仅 Wi-Fi）",
            .zhHant: "智慧下載（僅 Wi-Fi）",
            .en: "Smart Downloads (Wi-Fi Only)",
            .ja: "スマートダウンロード（Wi-Fiのみ）",
            .ko: "스마트 다운로드 (Wi-Fi 전용)",
            .ms: "Muat Turun Pintar (Wi-Fi Sahaja)"
        ],
        "nav.discord_rpc": [
            .zhHans: "Discord 独立状态 (RPC)",
            .zhHant: "Discord 獨立狀態 (RPC)",
            .en: "Discord Rich Presence",
            .ja: "Discord ステータス (RPC)",
            .ko: "Discord 활동 상태 (RPC)",
            .ms: "Discord Rich Presence"
        ]
    ]
}
