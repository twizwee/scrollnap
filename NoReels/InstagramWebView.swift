import Combine
import SwiftUI
import WebKit

struct InstagramWebView: UIViewRepresentable {
    let model: WebModel

    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
final class WebModel: NSObject, ObservableObject {
    /// Открытый раздел. Меняется только при смене раздела, а не на каждый адрес.
    @Published private(set) var tab: AppTab?
    /// Внешний адрес, который ждёт подтверждения.
    @Published var externalLink: URL?

    /// Частые изменения живут отдельно и не перерисовывают весь экран.
    let loading = LoadingState()
    let toasts = ToastState()

    /// Один на всё приложение: SwiftUI его не создаёт и не пересоздаёт.
    let webView: WKWebView
    private var currentURL: URL? { didSet { updateTab() } }
    private var filters: ContentFilters
    private var reelGate = ReelGate()
    private var lastReelHold = Date.distantPast
    private var subscriptions = Set<AnyCancellable>()
    /// Последняя страница каждого раздела и номер документа, в котором она открыта.
    private var tabPages: [AppTab: (item: WKBackForwardListItem, document: Int)] = [:]
    private var documentID = 0
    private var followTask: Task<Void, Never>?

    init(filters: ContentFilters, startURL: URL) {
        self.filters = filters

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default() // сессия переживает перезапуск
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        // Дополняет системный UA до вида Mobile Safari.
        let os = ProcessInfo.processInfo.operatingSystemVersion
        configuration.applicationNameForUserAgent =
            "Version/\(os.majorVersion).\(os.minorVersion) Mobile/15E148 Safari/604.1"
        webView = WKWebView(frame: .zero, configuration: configuration)

        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.underPageBackgroundColor = .black
        webView.scrollView.alwaysBounceVertical = true
        #if DEBUG
        webView.isInspectable = true // Safari → Develop: удобно чинить селекторы
        #endif

        let refresh = UIRefreshControl()
        refresh.tintColor = .white
        refresh.addTarget(self, action: #selector(pulledToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        installScript()
        observeWebView()
        webView.load(URLRequest(url: startURL))
    }

    func open(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    /// Переключение раздела. По возможности без перезагрузки: страница, прокрутка и черновик остаются на месте.
    func select(_ tab: AppTab) {
        followTask?.cancel() // предыдущий тап больше не нужен
        rememberPage() // уходим со страницы: сюда и вернёмся
        let page = livePage(of: tab)
        switch TabMove.plan(to: tab, from: webView.url, hasLivePage: page != nil) {
        case .reload:
            reload()
        case .history:
            if let page { webView.go(to: page) }
        case .link:
            followTask = Task { await follow(tab) }
        }
    }

    /// Тап по ссылке самого сайта: Instagram меняет экран без перезагрузки. Не вышло: грузим адрес как обычно.
    private func follow(_ tab: AppTab) async {
        let start = webView.url
        let followed = try? await webView.callAsyncJavaScript(
            InjectionScript.followLink, arguments: ["paths": tab.linkPaths], in: nil, contentWorld: .defaultClient
        ) as? Bool
        if followed == true {
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled || webView.url != start || webView.isLoading { return }
            }
        }
        if !Task.isCancelled, webView.url == start { open(tab.url) }
    }

    /// Страница раздела в истории текущего документа. После перезагрузки старые записи не в счёт.
    private func livePage(of tab: AppTab) -> WKBackForwardListItem? {
        guard let page = tabPages[tab], page.document == documentID, tab.contains(page.item.url) else { return nil }
        let list = webView.backForwardList
        return (list.backList + list.forwardList).contains { $0 === page.item } ? page.item : nil
    }

    private func updateTab() {
        rememberPage()
        let new = AppTab.containing(currentURL)
        if tab != new { tab = new }
    }

    private func rememberPage() {
        guard let item = webView.backForwardList.currentItem, item.url == webView.url,
              let tab = AppTab.containing(item.url) else { return }
        tabPages[tab] = (item, documentID)
    }

    /// Фильтры меняются на открытой странице. Новый скрипт понадобится только следующей загрузке.
    func apply(_ newFilters: ContentFilters) {
        guard newFilters != filters else { return }
        filters = newFilters
        installScript()
        webView.evaluateJavaScript(InjectionScript.update(to: newFilters), in: nil, in: .defaultClient)
    }

    private func installScript() {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(
            source: InjectionScript.source(for: filters),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient // изолирован от JS самой страницы
        ))
    }

    private func observeWebView() {
        webView.publisher(for: \.url)
            .removeDuplicates()
            .sink { [weak self] in self?.urlChanged($0) }
            .store(in: &subscriptions)
        loading.observe(webView)
    }

    /// Ловит и SPA-переходы (history.pushState), которые не проходят через WKNavigationDelegate.
    private func urlChanged(_ url: URL?) {
        let previous = currentURL
        guard let url else { return currentURL = nil }
        switch reelGate.verdict(for: url, from: previous, blockExplore: filters.hideExplore) {
        case .allow:
            currentURL = url
            reelGate.didMove(to: url, from: previous)
        case .nextReel:
            showNextReelToast()
            holdReel()
        case .blocked:
            showBlockedToast()
            leaveBlockedPage()
        }
    }

    /// Сайт сменил адрес на другой рилс. Даём странице вернуться самой, потом возвращаем её принудительно.
    private func holdReel() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            guard let self, let url = webView.url, let reel = reelGate.reel,
                  reelGate.verdict(for: url, from: currentURL, blockExplore: filters.hideExplore) == .nextReel
            else { return }
            // Второй раз подряд: удержать рилс не получается, уходим в Direct.
            let canHold = Date.now.timeIntervalSince(lastReelHold) > 10
            lastReelHold = .now
            replacePage(with: canHold ? reel : URLPolicy.direct)
        }
    }

    /// С разрешённого рилса возвращаемся туда, откуда пришли, иначе в Direct.
    private func leaveBlockedPage() {
        guard reelGate.reel != nil, let origin = reelGate.origin else { return replacePage(with: URLPolicy.direct) }
        if let item = webView.backForwardList.backList.last(where: { $0.url == origin }) {
            webView.go(to: item)
        } else {
            replacePage(with: origin)
        }
    }

    /// replace, а не load: иначе свайп назад снова вёл бы на запрещённую страницу.
    private func replacePage(with url: URL) {
        webView.callAsyncJavaScript("location.replace(url)", arguments: ["url": url.absoluteString], in: nil, in: .defaultClient) { [weak self] result in
            if case .failure = result { self?.open(url) }
        }
    }

    private func navigationBlocked() {
        showBlockedToast()
        if reelGate.reel != nil { return } // остаёмся на разрешённом рилсе
        // Уже в Direct: остаёмся на месте, чтобы не потерять открытый чат и черновик.
        if let current = webView.url, URLPolicy.isDirect(current) { return }
        open(URLPolicy.direct)
    }

    private func showBlockedToast() {
        show(filters.hideExplore ? "Reels и Explore выключены" : "Reels выключены")
    }

    private func showNextReelToast() {
        show("Следующий рилс выключен")
    }

    private func show(_ message: String) {
        toasts.show(message)
    }

    @objc private func pulledToRefresh() { reload() }

    private func reload() {
        if webView.url == nil {
            open(URLPolicy.direct)
        } else {
            webView.reload()
        }
    }

    private func loadFailed(_ error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        let error = error as NSError
        // -999: загрузка отменена, 102: прервана нашей же политикой навигации.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        show("Не удалось загрузить страницу. Проверь интернет")
    }
}

extension WebModel: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
        // Скрипт удержал рилс и просит показать тост. Никаких данных в этом адресе нет.
        if url.absoluteString == InjectionScript.nextReelSignal {
            decisionHandler(.cancel)
            return showNextReelToast()
        }
        // targetFrame == nil: ссылка просится в новое окно, считаем её основным фреймом.
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true

        switch URLPolicy.decide(url, isMainFrame: isMainFrame, blockExplore: filters.hideExplore) {
        case .allow:
            decisionHandler(.allow)
        case .ignore:
            decisionHandler(.cancel)
        case .block:
            switch reelGate.verdict(for: url, from: currentURL, blockExplore: filters.hideExplore) {
            case .allow:
                decisionHandler(.allow)
            case .nextReel:
                decisionHandler(.cancel)
                showNextReelToast()
            case .blocked:
                decisionHandler(.cancel)
                navigationBlocked()
            }
        case .openExternally(let target):
            decisionHandler(.cancel)
            // Сразу открываем только тап по веб-ссылке на самой странице.
            // Скрипты, iframe, tel:, sms: и mailto: сначала спрашивают.
            let isWebLink = ["http", "https"].contains(target.scheme?.lowercased() ?? "")
            if isWebLink, navigationAction.navigationType == .linkActivated, navigationAction.sourceFrame.isMainFrame {
                UIApplication.shared.open(target)
            } else {
                externalLink = target
            }
        }
    }

    /// target="_blank" и window.open: открываем в этом же WebView.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Пустое окно (window.open без адреса) не грузим, иначе оно затрёт текущую страницу.
        if ["http", "https"].contains(navigationAction.request.url?.scheme?.lowercased() ?? "") {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        documentID += 1
        updateTab()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadFailed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadFailed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reload()
    }
}
