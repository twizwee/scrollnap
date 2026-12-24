import AppKit
import WebKit

var failures = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "  ok   \(name)" : "  FAIL \(name)"); if !ok { failures += 1 } }

func policyTests() {
    print("URLPolicy")
    func d(_ s: String, main: Bool = true, explore: Bool = true) -> URLPolicy.Decision {
        URLPolicy.decide(URL(string: s)!, isMainFrame: main, blockExplore: explore)
    }
    for s in ["https://www.instagram.com/reels/", "https://www.instagram.com/reels", "https://www.instagram.com/reels/abc/?x=1",
              "https://instagram.com/REELS/", "http://www.instagram.com//reels/", "https://www.instagram.com/%72eels/",
              "https://www.instagram.com/reel/abc/", "https://www.instagram.com/friend/reels/", "https://www.instagram.com/friend/reel/abc/",
              "https://www.instagram.com/share/reel/abc", "https://www.facebook.com/reel/123",
              "https://www.instagram.com/explore/", "https://www.instagram.com/explore/tags/cats/", "https://www.instagram.com/explore/search/"] {
        check("block \(s)", d(s) == .block)
    }
    for s in ["https://www.instagram.com/", "https://www.instagram.com/direct/inbox/", "https://www.instagram.com/direct/t/123/",
              "https://www.instagram.com/accounts/activity/", "https://www.instagram.com/accounts/login/?next=/reels/",
              "https://www.instagram.com/reelsfan/", "https://www.instagram.com/explorer/", "https://www.instagram.com/p/abc/",
              "https://www.instagram.com/stories/friend/1/", "https://www.instagram.com/challenge/abc/", "https://m.facebook.com/login.php",
              "https://accountscenter.meta.com/", "https://auth.meta.com/x", "about:blank"] {
        check("allow \(s)", d(s) == .allow)
    }
    check("explore allowed when toggle off", d("https://www.instagram.com/explore/", explore: false) == .allow)
    check("reels blocked when explore toggle off", d("https://www.instagram.com/reels/", explore: false) == .block)
    for s in ["https://example.com/a", "https://notinstagram.com/", "https://instagram.com.evil.com/reels/", "mailto:a@b.c"] {
        check("external \(s)", d(s) == .openExternally(URL(string: s)!))
    }
    let shim = "https://l.instagram.com/?u=https%3A%2F%2Fexample.com%2Fa&e=1"
    check("shim opens as is, Meta validates", d(shim) == .openExternally(URL(string: shim)!))
    check("shim shows real host", URLPolicy.displayName(URL(string: shim)!) == "example.com")
    check("shim to internal page stays inside", d("https://l.instagram.com/?u=https%3A%2F%2Fwww.instagram.com%2Fp%2Fa%2F") == .allow)
    for s in ["data:text/html,hi", "blob:https://www.instagram.com/1", "about:srcdoc", "javascript:alert(1)", "file:///etc/hosts"] { check("ignored \(s)", d(s) == .ignore) }
    check("shim to reels is blocked", d("https://l.instagram.com/?u=https%3A%2F%2Fwww.instagram.com%2Freels%2Fa%2F") == .block)
    check("app scheme ignored", d("instagram://user?username=x") == .ignore)
    check("captcha iframe allowed", d("https://www.google.com/recaptcha/api2/anchor", main: false) == .allow)
}

@MainActor final class Page: NSObject, WKNavigationDelegate {
    let web: WKWebView; let window: NSWindow
    var requested: [String] = []; var loadingFixture = false; var allowNetwork = false
    var finished: CheckedContinuation<Void, Never>?
    init(_ f: ContentFilters) {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        if !CommandLine.arguments.contains("noscript") { c.userContentController.addUserScript(WKUserScript(source: InjectionScript.source(for: f), injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)) }
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 760), configuration: c)
        window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        super.init()
        web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Mobile/15E148 Safari/604.1"
        window.contentView = web; window.orderFrontRegardless(); web.navigationDelegate = self
        web.perform(Selector(("_setWindowOcclusionDetectionEnabled:")), with: nil) // окна тестов перекрывают друг друга
    }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if loadingFixture || allowNetwork { decisionHandler(.allow); return }
        requested.append(a.request.url?.absoluteString ?? "?"); decisionHandler(.cancel)
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finished?.resume(); finished = nil }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { print("  load error \(e.localizedDescription)"); finished?.resume(); finished = nil }
    func load(_ html: String, _ url: String) async {
        loadingFixture = true
        await withCheckedContinuation { finished = $0; web.loadHTMLString(html, baseURL: URL(string: url)!) }
        loadingFixture = false; await pause(1.5)
    }
    func open(_ url: String) async {
        allowNetwork = true
        await withCheckedContinuation { finished = $0; web.load(URLRequest(url: URL(string: url)!)) }
        await pause(3)
    }
    func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func js(_ s: String) async -> Any? { do { return try await web.evaluateJavaScript(s) } catch { print("  js error \(error)"); return nil } }
    func shown(_ id: String) async -> Bool {
        (await js("(()=>{const r=document.getElementById('\(id)').getBoundingClientRect();return r.height>0&&getComputedStyle(document.getElementById('\(id)')).visibility==='visible'})()")) as? Bool ?? false
    }
}

func post(_ id: String, header: String, body: String = "") -> String {
    "<article id='\(id)'><div style='height:60px'><a href='/user\(id)/'>user\(id)</a> \(header)</div><div style='height:300px;background:#ccc'></div><p>\(body) \(id)</p></article>"
}
let nav = "<div id='webnav' style='position:fixed;left:0;right:0;bottom:0;height:50px;display:flex'><div><a href='/'>H</a></div><div><a id='nx' href='/explore/'>E</a></div><div><a id='nr' href='/reels/'>R</a></div><div><a href='/direct/inbox/'>D</a></div><div><a href='/me/'>me</a></div></div>"
let header = "<header id='top' style='height:44px'><a href='/'>Instagram</a> <a href='/accounts/activity/'>act</a> <a id='dm' href='/direct/inbox/'>dm</a></header>"
let suggested = "<section><div id='block'><div><span>Suggested for you</span><a href='/explore/people/'>See all</a></div><div><a href='/x/'>x</a><button>Follow</button></div></div></section>"
let feed = """
<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'>\(header)
<div id='stories'><a href='/stories/friend/'>friend</a></div><main id='feed'>
\(post("friend", header: "<span>2 h</span>", body: "caption <a id='tag' href='/explore/tags/cats/'>#cats</a> <a id='rl' href='/friend/reel/123/'>reel</a> <span>реклама</span> <span>Suggested for you</span>"))
\(post("ad", header: "<span>Sponsored</span>"))
\(post("adru", header: "<span>Реклама</span>"))
\(post("sugg", header: "<span>Suggested for you</span>"))
\(post("foll", header: "• <button>Подписаться</button>"))
\(suggested)
\(post("friend2", header: "<span>3 h</span>"))
<a id='ptab' href='/friend/reels/'>tab</a><div role='button' id='ico'><svg aria-label='Reels' width=10 height=10></svg></div>
\((1...9).map { post("tail\($0)", header: "<span>Sponsored</span>") }.joined())
</main>\(nav)</body>
"""

@MainActor func pageTests() async {
    print("Лента, все фильтры включены")
    let all = ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true)
    let p = Page(all)
    await p.load(feed, "https://www.instagram.com/")
    for id in ["friend", "friend2", "stories", "top", "dm", "tag", "feed"] { check("виден \(id)", await p.shown(id)) }
    for id in ["ad", "adru", "sugg", "foll", "block", "webnav", "ptab", "ico", "tail1"] { check("скрыт \(id)", !(await p.shown(id))) }
    check("хвост рекламы держит высоту (нет бесконечной догрузки)", (await p.js("document.getElementById('tail9').getBoundingClientRect().height>0 && getComputedStyle(document.getElementById('tail9')).visibility==='hidden'")) as? Bool == true)
    check("хештег не кликается", (await p.js("getComputedStyle(document.getElementById('tag')).pointerEvents")) as? String == "none")
    _ = await p.js("document.querySelector('main').insertAdjacentHTML('afterbegin', `\(post("late", header: "<span>Sponsored</span>"))`); 1")
    await p.pause(1.5)
    check("реклама, догруженная позже, скрыта", !(await p.shown("late")))
    _ = await p.js("document.getElementById('late').innerHTML=`<div style='height:60px'>friend3</div><p>hi</p>`; 1")
    await p.pause(1.5)
    check("переиспользованный узел с постом друга снова виден", await p.shown("late"))
    _ = await p.js("document.getElementById('rl').click(); 1"); await p.pause(0.5)
    check("тап по reel уходит в WKNavigationDelegate", p.requested == ["https://www.instagram.com/friend/reel/123/"])
    p.requested = []
    _ = await p.js("history.pushState({}, '', '/reels/abc/'); document.body.appendChild(document.createElement('i')); 1"); await p.pause(1.5)
    check("SPA-переход на /reels/ -> /direct/inbox/", p.requested.first == "https://www.instagram.com/direct/inbox/")

    print("Чат")
    let chat = "<!doctype html><body style='margin:0'><div id='m1'>реклама</div><div id='m2'>Suggested for you</div><div id='m3' role=button><svg aria-label='Reels' width=10 height=10></svg>card</div><div id='comp' style='position:fixed;bottom:0;height:50px'><textarea></textarea><a href='/'>1</a><a href='/direct/inbox/'>2</a><a href='/explore/'>3</a></div></body>"
    await p.load(chat, "https://www.instagram.com/direct/t/1/")
    for id in ["m1", "m2", "m3", "comp"] { check("виден \(id)", await p.shown(id)) }
    await p.load("<!doctype html><body style='margin:0'><p id='row'>chat</p>\(nav)</body>", "https://www.instagram.com/direct/inbox/")
    check("inbox: веб-навигация скрыта", !(await p.shown("webnav")))
    check("inbox: список виден", await p.shown("row"))
}
@MainActor func offTests() async {

    print("Фильтры выключены")
    let q = Page(ContentFilters(hideExplore: false, hideSuggested: false, hideAds: false))
    await q.load(feed, "https://www.instagram.com/")
    for id in ["friend", "ad", "sugg", "foll", "block"] { check("виден \(id)", await q.shown(id)) }
    for id in ["ptab", "ico"] { check("Reels всё равно скрыты: \(id)", !(await q.shown(id))) }

    print("Чужой домен")
    await q.load(feed, "https://m.facebook.com/")
    check("скрипт не работает вне instagram.com", (await q.js("document.getElementById('noreels-style')===null")) as? Bool == true)

}
@MainActor func liveTests() async {
    print("Живая страница instagram.com без входа")
    let live = Page(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
    await live.open("https://www.instagram.com/direct/inbox/")
    print("  url:", live.web.url?.absoluteString ?? "nil")
    check("CSS применился, CSP не мешает", (await live.js("(()=>{const s=document.getElementById('noreels-style');if(!s||!s.sheet||!s.sheet.cssRules.length)return false;const a=document.createElement('a');a.href='/reels/';a.textContent='x';document.body.appendChild(a);const d=getComputedStyle(a).display;a.remove();return d==='none'})()")) as? Bool == true)
    check("поля входа на месте", ((await live.js("document.querySelectorAll('input').length")) as? Int ?? 0) >= 2)
}

setvbuf(stdout, nil, _IOLBF, 0)
policyTests()
gateTests()
nativeTests()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("perf") { Task { @MainActor in async let a: Void = observerTests(); async let b: Void = guardTests(); async let c: Void = videoTests(); _ = await (a, b, c); print("failures", failures); exit(0) }; app.run() }
if CommandLine.arguments.contains("width") { Task { @MainActor in await widthTests(); print("failures", failures); exit(0) }; app.run() }
if CommandLine.arguments.contains("debug") { Task { @MainActor in await liveReelTests(); exit(0) }; app.run() }
Task { @MainActor in async let a: Void = pageTests(); async let b: Void = offTests(); async let c: Void = liveTests(); async let d: Void = reelTests(); async let e: Void = liveReelTests(); async let f: Void = widthTests(); async let g: Void = observerTests(); async let h: Void = guardTests(); async let i: Void = videoTests(); _ = await (a, b, c, d, e, f, g, h, i); print(failures == 0 ? "ALL PASSED" : "FAILURES: \(failures)"); exit(failures == 0 ? 0 : 1) }
DispatchQueue.main.asyncAfter(deadline: .now() + 50) { print("TIMEOUT"); exit(2) }
app.run()
