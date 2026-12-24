import Foundation

/// Чистые правила навигации: что открыть внутри, что заблокировать, что отдать системе.
enum URLPolicy {
    enum Decision: Equatable {
        case allow
        case block
        case openExternally(URL)
        case ignore
    }

    static let direct = URL(string: "https://www.instagram.com/direct/inbox/")!
    static let feed = URL(string: "https://www.instagram.com/")!
    static let notifications = URL(string: "https://www.instagram.com/accounts/activity/")!
    static let explore = URL(string: "https://www.instagram.com/explore/")!

    /// Домены, которые остаются внутри WebView (вход, проверки, Accounts Center, CDN).
    private static let internalDomains = [
        "instagram.com", "cdninstagram.com", "instagr.am", "ig.me",
        "facebook.com", "facebook.net", "fbcdn.net", "fbsbx.com", "fb.com",
        "meta.com",
    ]

    static func decide(_ url: URL, isMainFrame: Bool, blockExplore: Bool) -> Decision {
        // iframe не трогаем: в них живут капча и проверки входа.
        guard isMainFrame else { return .allow }

        switch url.scheme?.lowercased() {
        case "http", "https":
            break
        case "about":
            return url.absoluteString == "about:blank" ? .allow : .ignore
        case "mailto", "tel", "sms":
            return .openExternally(url)
        default:
            // instagram://, itms-apps:// и прочие «откройте приложение».
            // data: и blob: тоже сюда: адресной строки нет, поддельную страницу не отличить.
            return .ignore
        }

        if let target = linkShimTarget(url) {
            let decision = decide(target, isMainFrame: true, blockExplore: blockExplore)
            // Наружу отдаём саму обёртку: пусть Meta проверит ссылку и предупредит, если она опасна.
            if case .openExternally = decision { return .openExternally(url) }
            return decision
        }
        if isBlocked(url, blockExplore: blockExplore) { return .block }
        return isInternal(url) ? .allow : .openExternally(url)
    }

    /// Закрыто по умолчанию: /reels/*, /reel/ID, /username/reels/, /username/reel/ID, /share/reel/ID и /explore/*.
    /// Единственное исключение, один открытый рилс, делает ReelGate.
    static func isBlocked(_ url: URL, blockExplore: Bool) -> Bool {
        let isInstagram = matches(url, "instagram.com")
        guard isInstagram || matches(url, "facebook.com") else { return false }
        let segments = pathSegments(url)
        if segments.prefix(2).contains(where: { $0 == "reel" || $0 == "reels" }) { return true }
        return isInstagram && blockExplore && segments.first == "explore"
    }

    /// ID рилса из /reel/ID, /reels/ID и /username/reel/ID. Регистр важен: это разные рилсы.
    /// У /reels/, /reels/audio/… и /username/reels/ идентификатора нет, это ленты.
    static func reelID(_ url: URL) -> String? {
        guard matches(url, "instagram.com") else { return nil }
        let segments = url.path.split(separator: "/").map(String.init)
        guard let index = segments.prefix(2).firstIndex(where: { ["reel", "reels"].contains($0.lowercased()) }),
              segments.first?.lowercased() != "share",
              index + 1 < segments.count
        else { return nil }
        return isShortcode(segments[index + 1]) ? segments[index + 1] : nil
    }

    /// Ссылка «Поделиться»: /share/reel/ТОКЕН. Сервер сам перенаправляет её на /reel/ID.
    static func isReelShareLink(_ url: URL) -> Bool {
        let segments = url.path.split(separator: "/").map(String.init)
        return matches(url, "instagram.com") && segments.count >= 3
            && segments[0].lowercased() == "share" && segments[1].lowercased() == "reel" && isShortcode(segments[2])
    }

    private static func isShortcode(_ text: String) -> Bool {
        text.range(of: "^[A-Za-z0-9_-]{10,}$", options: .regularExpression) != nil
    }

    static func isDirect(_ url: URL) -> Bool {
        matches(url, "instagram.com") && pathSegments(url).first == "direct"
    }

    static func pathSegments(_ url: URL) -> [String] {
        url.path.lowercased().split(separator: "/").map(String.init)
    }

    static func matches(_ url: URL, _ domain: String) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }

    /// Что показать человеку перед открытием: настоящий сайт, а не обёртку l.instagram.com.
    /// Для tel:, sms: и mailto: показываем адрес целиком: у них «хост» ничего не говорит о том, что откроется.
    static func displayName(_ url: URL) -> String {
        let target = linkShimTarget(url) ?? url
        guard ["http", "https"].contains(target.scheme?.lowercased() ?? "") else { return target.absoluteString }
        return target.host ?? target.absoluteString
    }

    private static func isInternal(_ url: URL) -> Bool {
        internalDomains.contains { matches(url, $0) }
    }

    /// Instagram оборачивает внешние ссылки в l.instagram.com/?u=<адрес>. Достаём настоящий адрес.
    private static func linkShimTarget(_ url: URL) -> URL? {
        guard ["l.instagram.com", "l.facebook.com", "lm.facebook.com"].contains(url.host?.lowercased() ?? ""),
              // Ровно один u: если их несколько, Meta может открыть не тот адрес, который мы показали.
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter({ $0.name == "u" }),
              items.count == 1, let raw = items[0].value,
              let target = URL(string: raw),
              ["http", "https"].contains(target.scheme?.lowercased() ?? ""),
              target.host != url.host
        else { return nil }
        return target
    }
}

/// Режим одного рилса: пропускает рилс, открытый из Direct, профиля или ленты, и никакой другой,
/// пока пользователь не ушёл с него.
struct ReelGate {
    enum Verdict: Equatable {
        case allow
        case nextReel // другой рилс, пока открыт разрешённый
        case blocked // лента Reels, Explore
    }

    private(set) var reel: URL?
    private(set) var origin: URL?

    func verdict(for url: URL, from current: URL?, blockExplore: Bool) -> Verdict {
        guard URLPolicy.isBlocked(url, blockExplore: blockExplore) else { return .allow }
        let id = URLPolicy.reelID(url)
        guard id != nil || URLPolicy.isReelShareLink(url) else { return .blocked }
        if let reel { return id == URLPolicy.reelID(reel) ? .allow : .nextReel }
        // Из Explore рилсы не открываем, даже если сам Explore включён в настройках.
        if let current, URLPolicy.pathSegments(current).first == "explore" { return .blocked }
        return .allow
    }

    /// Страница действительно сменилась на разрешённую.
    mutating func didMove(to url: URL, from previous: URL?) {
        if URLPolicy.reelID(url) != nil {
            if reel == nil { (reel, origin) = (url, previous) }
        } else if let id = reel.flatMap(URLPolicy.reelID), url.pathComponents.contains(id) {
            return // комментарии того же рилса: /p/ID/comments/
        } else if !URLPolicy.isReelShareLink(url) {
            (reel, origin) = (nil, nil)
        }
    }
}
