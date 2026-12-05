import SwiftUI
import Foundation

// MARK: - Language choice

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case ja
    case en

    var id: String { rawValue }

    /// Shown in the picker. The two language names are written in their own language
    /// on purpose, so they can always be found.
    var label: String {
        switch self {
        case .system: return L.t("Follow System")
        case .ja: return "日本語"
        case .en: return "English"
        }
    }
}

// MARK: - Localizer
//
// English source strings are the keys. Japanese lives in the table below.
// A missing entry falls back to the English text.

enum L {
    nonisolated(unsafe) static var isJapanese: Bool = systemPrefersJapanese()

    static let storageKey = "twilight.language"

    static var locale: Locale {
        Locale(identifier: isJapanese ? "ja_JP" : "en_US")
    }

    static func apply(_ language: AppLanguage) {
        switch language {
        case .ja: isJapanese = true
        case .en: isJapanese = false
        case .system: isJapanese = systemPrefersJapanese()
        }
    }

    static func applyStored() {
        let raw = UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue
        apply(AppLanguage(rawValue: raw) ?? .system)
    }

    static func systemPrefersJapanese() -> Bool {
        (Locale.preferredLanguages.first ?? "en").hasPrefix("ja")
    }

    static func t(_ key: String) -> String {
        isJapanese ? (ja[key] ?? key) : key
    }

    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: locale, arguments: args)
    }

    /// "1 connection" / "3 connections" / "3 件の接続"
    static func connections(_ count: Int) -> String {
        count == 1 ? t("1 connection") : f("%d connections", count)
    }

    private static let ja: [String: String] = [
        // App and menus
        "Twilight": "Twilight",
        "Refresh Now": "今すぐ更新",
        "Show All Connections": "すべての接続を表示",
        "Showing All Connections": "すべての接続を表示中",
        "Only Your Connections": "自分の接続のみ",
        "Show Only Your Connections": "自分の接続のみに戻す",
        "Clear Selection": "選択を解除",
        "Language": "言語",
        "Follow System": "システムに従う",
        "General": "一般",
        "Map": "地図",
        "Show Arc to Destination": "通信先までの線を表示",
        "Settings": "設定",

        // Map
        "This Mac": "このMac",
        "Zoom In": "拡大",
        "Zoom Out": "縮小",
        "Show Whole World": "世界全体を表示",
        "Go to This Mac": "このMacの位置へ",
        "Map Zoom": "地図の倍率",
        "World map": "世界地図",

        // List
        "Destinations": "通信先",
        "Search Destinations": "通信先を検索",
        "Sort": "並び替え",
        "Sort by Traffic": "通信量順",
        "Sort by App": "アプリ順",
        "Sort by Country": "国順",
        "Filter": "絞り込み",
        "Filter by App": "アプリで絞り込み",
        "Filter by Country": "国で絞り込み",
        "All Apps": "すべてのアプリ",
        "All Countries": "すべての国",
        "Clear Filters": "絞り込みを解除",
        "1 connection": "1 件の接続",
        "%d connections": "%d 件の接続",
        "Unknown Location": "場所不明",
        "Locating…": "場所を確認中…",

        // Details
        "Details": "詳細",
        "IP Address": "IPアドレス",
        "Hostname": "ホスト名",
        "Location": "場所",
        "Coordinates": "座標",
        "Distance": "距離",
        "Provider": "プロバイダ",
        "Remote Ports": "接続先ポート",
        "Protocol": "プロトコル",
        "State": "状態",
        "Used By": "使っているアプリ",
        "Connections": "接続数",
        "Traffic": "通信量",
        "Received": "受信",
        "Sent": "送信",
        "Not Available": "取得できません",
        "Resolving…": "逆引き中…",
        "Copy IP Address": "IPアドレスをコピー",

        // Summary (nothing selected)
        "Overview": "概要",
        "Countries": "国",
        "Apps": "アプリ",
        "Top Countries": "主な国",
        "Top Apps": "主なアプリ",
        "Select a destination to see where it is and which app is using it.":
            "通信先を選ぶと、場所と使っているアプリがここに表示されます。",

        // Empty and status messages
        "No Remote Connections": "外部との接続はありません",
        "Destinations appear here as soon as an app connects to the internet.":
            "アプリがインターネットに接続すると、ここに表示されます。",
        "No Matches": "一致する通信先はありません",
        "Try a different search or filter.": "検索語や絞り込みを変えてみてください。",
        "Locating %d destinations": "%d 件の場所を確認中",
        "Location service is busy. Retrying shortly.": "位置情報サービスが混み合っています。少し待ってから再試行します。",
        "Could not reach the location service.": "位置情報サービスに接続できません。",
        "Unexpected response from the location service.": "位置情報サービスから想定外の応答がありました。",
        "Locations are estimated from IP addresses using ip-api.com.": "場所は ip-api.com で IP アドレスから推定しています。",
        "Only your own connections are shown.": "自分のユーザーの接続だけを表示しています。",
        "The connection list could not be read.": "接続の一覧を読み取れませんでした。",

        // Administrator access (Touch ID)
        "Administrator Access": "管理者権限",
        "Twilight wants to read the network connections of every user and system service.":
            "Twilight がすべてのユーザーとシステムサービスのネットワーク接続を読み取ろうとしています。",
        "Authenticating…": "認証中…",
        "Authentication was cancelled.": "認証はキャンセルされました。",
        "Authentication failed.": "認証できませんでした。",
        "The helper could not be started.": "ヘルパーを起動できませんでした。",
        "Authorized": "認証済み",
        "Not Authorized": "未認証",
        "Authorization lasts until you quit Twilight.": "認証は Twilight を終了するまで有効です。",
        "Approve with Touch ID or your password. Nothing is asked at launch.":
            "Touch ID またはパスワードで承認します。起動時には何も求めません。",
        "Touch ID for Administrator Access": "管理者権限に Touch ID を使う",
        "This Mac could not start the helper directly. To approve with Touch ID instead, run this once in Terminal:":
            "このMacではヘルパーを直接起動できませんでした。代わりに Touch ID で承認するには、ターミナルで次を一度だけ実行してください:",
        "After that, Twilight asks for Touch ID instead of a password.":
            "以後、Twilight はパスワードの代わりに Touch ID を求めます。",
        "Copy Command": "コマンドをコピー",

        // Connection states
        "Established": "確立済み",
        "Connecting": "接続処理中",
        "Handshake": "ハンドシェイク中",
        "Closing": "切断中",
        "Close Wait": "切断待ち",
        "Last Ack": "最終確認待ち",
        "Time Wait": "終了待機",
        "Listening": "待ち受け",
        "Closed": "閉じています",
        "Active": "使用中",

        // Units and coordinates
        "%@/s": "%@/秒",
        "%@ km": "%@ km",
        "Less than 100 km": "100 km 未満",
        "%@° N": "北緯 %@°",
        "%@° S": "南緯 %@°",
        "%@° E": "東経 %@°",
        "%@° W": "西経 %@°",
    ]
}

// MARK: - Locale-aware formatting

enum Fmt {
    static func integer(_ value: Int) -> String {
        value.formatted(.number.locale(L.locale))
    }

    private static func decimal(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(L.locale))
    }

    /// Decimal (SI) units like Finder: 1 KB = 1000 bytes.
    static func bytes(_ value: UInt64) -> String {
        if value < 1000 { return "\(integer(Int(value))) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var size = Double(value) / 1000
        var index = 0
        while size >= 1000 && index < units.count - 1 {
            size /= 1000
            index += 1
        }
        let digits = size >= 100 ? 0 : (size >= 10 ? 1 : 2)
        return "\(decimal(size, digits: digits)) \(units[index])"
    }

    /// Bytes per second, e.g. "1.2 MB/s" / "1.2 MB/秒".
    static func rate(_ bytesPerSecond: Double) -> String {
        L.f("%@/s", bytes(UInt64(max(0, bytesPerSecond.rounded()))))
    }

    static func distance(_ km: Double) -> String {
        if km < 100 { return L.t("Less than 100 km") }
        return L.f("%@ km", integer(Int(km.rounded())))
    }

    static func latitude(_ value: Double) -> String {
        L.f(value >= 0 ? "%@° N" : "%@° S", decimal(abs(value), digits: 2))
    }

    static func longitude(_ value: Double) -> String {
        L.f(value >= 0 ? "%@° E" : "%@° W", decimal(abs(value), digits: 2))
    }

    static func coordinate(lat: Double, lon: Double) -> String {
        "\(latitude(lat)), \(longitude(lon))"
    }

    /// "x2.5" style zoom badge, using the locale's decimal separator.
    static func zoom(_ value: Double) -> String {
        "\u{00D7}" + decimal(value, digits: value < 10 ? 1 : 0)
    }
}