import Foundation

/// Разделы нижней панели.
enum AppTab: String, Identifiable {
    case direct, feed, notifications, search

    static func visible(hideExplore: Bool) -> [AppTab] {
        hideExplore ? [.direct, .feed, .notifications] : [.direct, .feed, .search, .notifications]
    }

    static func containing(_ url: URL?) -> AppTab? {
        [AppTab.direct, .feed, .notifications, .search].first { $0.contains(url) }
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .direct: "Direct"
        case .feed: "Лента"
        case .notifications: "Уведомления"
        case .search: "Поиск"
        }
    }

    var icon: String {
        switch self {
        case .direct: "paperplane"
        case .feed: "house"
        case .notifications: "heart"
        case .search: "magnifyingglass"
        }
    }

    var url: URL {
        switch self {
        case .direct: URLPolicy.direct
        case .feed: URLPolicy.feed
        case .notifications: URLPolicy.notifications
        case .search: URLPolicy.explore
        }
    }

    /// Адреса, по которым ищем ссылку на раздел на самой странице.
    var linkPaths: [String] {
        switch self {
        case .direct: ["/direct/inbox/"]
        case .feed: ["/"]
        case .notifications: ["/notifications/", "/accounts/activity/"]
        case .search: ["/explore/"]
        }
    }

    func contains(_ url: URL?) -> Bool {
        guard let url, URLPolicy.matches(url, "instagram.com") else { return false }
        let path = URLPolicy.pathSegments(url)
        switch self {
        case .direct: return path.first == "direct"
        case .feed: return path.isEmpty
        case .notifications: return path.first == "notifications" || path.starts(with: ["accounts", "activity"])
        case .search: return path.first == "explore"
        }
    }

    /// Главная страница раздела: список чатов, а не открытый чат.
    func isRoot(_ url: URL?) -> Bool {
        guard let url, contains(url) else { return false }
        return linkPaths.contains("/" + URLPolicy.pathSegments(url).map { $0 + "/" }.joined())
    }
}

/// Как открыть раздел, от самого бережного способа к перезагрузке.
enum TabMove: Equatable {
    case reload // повторный тап по открытому разделу
    case history // страница раздела жива в истории этого же документа: лента вернётся на то же место
    case link // ссылка самого сайта, а если её нет, обычная загрузка

    static func plan(to tab: AppTab, from current: URL?, hasLivePage: Bool) -> TabMove {
        if tab.isRoot(current) { return .reload }
        if tab.contains(current) { return .link } // из чата к списку чатов
        return hasLivePage ? .history : .link
    }
}
