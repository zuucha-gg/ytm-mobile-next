# YTM Mobile Next (Android & iOS)

<p align="center">
  <strong>Native Mobile Clients for YouTube Music — Android (Kotlin / Jetpack Compose) &amp; iOS (Swift 5.9 / SwiftUI)</strong><br/>
  Formerly <code>ytm-desk-android</code> · Companion to <a href="https://github.com/zuucha-gg/ytm-desk-next">YTM Desk Next</a>
</p>

<p align="center">
  <a href="#english">English</a> · <a href="#简体中文">简体中文</a> ·
  <a href="https://github.com/zuucha-gg/ytm-mobile-next/releases">Downloads (APK &amp; IPA)</a> ·
  <a href="https://github.com/zuucha-gg/ytm-desk-next">Desktop App (Win / macOS / Linux)</a>
</p>

---

<a id="english"></a>

## English

**YTM Mobile Next** is the unified mobile repository for **YTM Desk Next**, housing two 100% native clients side by side:
- **Android (`app/`)**: Built with **Kotlin, Jetpack Compose, Material 3, AndroidX Media3 (ExoPlayer), and Kuromoji** (`minSdk 26`, `targetSdk 36`, `applicationId = app.ytmdesk.android.rewrite` preserved for seamless upgrades).
- **iOS (`ios/`)**: Built with **pure Swift 5.9, SwiftUI, AVFoundation, MediaPlayer, CoreHaptics, and zero external dependencies** (`iOS 16.0+`, distributed as an unsigned sideload `.ipa`).

### Feature Matrix

| Module | Android (`app/`) | iOS (`ios/`) |
| :--- | :---: | :---: |
| **Home, Explore, Search, Library & Artist All-Songs** | ✅ | ✅ |
| **6-Source Word-Synced Lyrics** (AMLL TTML · Kugou KRC · Better Lyrics · Unison · LRCLIB · YTM) | ✅ | ✅ |
| **Multi-Source Translation & Offline Japanese Romaji** (Kangxi-normalized JA lock) | ✅ (Kuromoji) | ✅ (CFStringTokenizer) |
| **Lyrics Tools**: Timing Editor (`±5s` + per-line), Poster Generator (themes + share/save), Cache Manager, Daily Better Lyrics Verify | ✅ | ✅ |
| **10-Band EQ + AutoEQ Headphone Presets, Speed, Loudness Norm, Sleep Timer & Alarm** | ✅ | ✅ |
| **Music Haptics** (Beat-synced tactile feedback) | ✅ (RichTap / Haptics) | ✅ (CoreHaptics) |
| **Offline Batch Downloads, Smart Downloads (`50–500`), Weak-Network Resilience** | ✅ | ✅ |
| **External Playlist Import & Health Check** (Spotify / NetEase / QQ / Apple / YouTube / Text) | ✅ | ✅ |
| **Local Listening Recap, JSON Backup/Restore, Proxy Config & 6-Language UI** | ✅ | ✅ |
| **LAN PC Remote Connect, Listen Together, Last.fm / ListenBrainz Scrobble** | ✅ | ✅ |
| **Guest Mode & One-Time Guest Login (Auto Sign-Out at Midnight `00:00`)** | Planned | ✅ |
| **Android Auto, Chromecast & Floating Lyrics Overlay** | ✅ | N/A (OS limit) |

### Installation

Download the latest installers from [GitHub Releases](https://github.com/zuucha-gg/ytm-mobile-next/releases):

#### Android (`.apk`)
- Download `ytm-mobile-next-*.apk` (or `ytm-desk-android-*.apk`) and install directly. Existing `ytm-desk-android` installs upgrade in place without losing data.

#### iOS Sideload (`.ipa`)
- Download `YTM-Mobile-Next-iOS.ipa` (unsigned Release build, iOS 16.0+).
- Sideload onto your iPhone/iPad using **AltStore**, **SideStore**, **Sideloadly**, **LiveContainer**, or **TrollStore**.
- On first launch (standard Apple ID sideload), go to **Settings → General → VPN & Device Management** and trust your developer profile.

### Building from Source

```bash
# Android
./gradlew testDebugUnitTest assembleRelease

# iOS (on macOS with Xcode 16 + XcodeGen)
cd ios && xcodegen generate
xcodebuild -project YTMobileNext.xcodeproj -scheme YTMobileNext -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO
```

---

<a id="简体中文"></a>

## 简体中文

**YTM Mobile Next**（原 `ytm-desk-android`）是 **YTM Desk Next** 的移动端双平台原生仓库，同时维护两套纯原生客户端：
- **Android (`app/`)**：基于 **Kotlin + Jetpack Compose + Material 3 + Media3 (ExoPlayer) + Kuromoji**（保留 `app.ytmdesk.android.rewrite` 包名，老版本可直接无损覆盖升级）。
- **iOS (`ios/`)**：基于 **纯 Swift 5.9 + SwiftUI + AVFoundation + CoreHaptics**（零第三方依赖，支持 `iOS 16.0+`，提供未签名侧载 `.ipa`）。

### 双端核心能力

- **完整浏览与歌手全曲**：首页、探索与榜单、聚合搜索、个人/本地音乐库、**歌手页全部歌曲**、横竖屏自适应与全屏沉浸模式。
- **6 源逐字歌词 & 完整歌词工具**：
  - 支持 **AMLL TTML**、**酷狗 KRC**、**Better Lyrics（含每日自动验证）**、**Unison**、**LRCLIB**、**YouTube 原词** 与单曲锁源。
  - 多源自动翻译 + 离线日语罗马音（含康熙部首规范化与日语锁，防误标拼音）。
  - 内置 **歌词时间轴微调编辑器（`±5s` 偏移 + 逐行校准）**、**多主题高清歌词海报生成（分享/存相册）**、**歌词缓存管理**。
- **专业音效、触感与定时**：10 段 EQ + **AutoEQ 耳机频响预设库**、倍速播放、响度均衡、**音乐节奏震动（Android Haptics/RichTap · iOS CoreHaptics）**、睡眠定时与定时播歌闹钟。
- **离线、智能缓存与弱网保护**：批量歌单离线下载、**Smart Downloads 智能缓存（Wi-Fi 下自动缓存常听/收藏曲目）**、弱网自动降码率、离线队列自动跳过未下载曲目。
- **外部歌单导入与体检**：支持 **Spotify / 网易云 / QQ 音乐 / Apple Music / YouTube 链接及纯文本** 批量解析匹配、去重/失效体检，一键保存为本地歌单或加入队列。
- **互联、统计、备份与多语言**：局域网 PC 双向遥控、共同收听（Listen Together）、Last.fm / ListenBrainz 听歌同步、本地 Recap 年度统计、JSON 完整备份与恢复、内置代理配置、完整 6 语言界面（iOS 另已内置游客单次登录午夜 12 点自动退出；Android 独享 Android Auto 车载、Chromecast 投屏与系统悬浮歌词）。

### 安装方式

前往 [Releases 页面](https://github.com/zuucha-gg/ytm-mobile-next/releases) 下载：

- **Android**：下载最新 `.apk` 直接安装（旧版 `ytm-desk-android` 可直接覆盖升级，数据不丢失）。
- **iOS（侧载 `.ipa`）**：下载 `YTM-Mobile-Next-iOS.ipa`，使用 **AltStore / SideStore / Sideloadly / LiveContainer / TrollStore** 签名安装到 iPhone / iPad（普通 Apple ID 首次安装后在「设置 → 通用 → VPN 与设备管理」中信任证书即可打开）。
