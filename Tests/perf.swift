import Foundation
import WebKit

func nativeTests() {
    print("Вкладки и статус загрузки")
    let u = { (s: String) in URL(string: "https://www.instagram.com" + s)! }
    check("разделы узнаются по адресу", AppTab.containing(u("/")) == .feed && AppTab.containing(u("/direct/t/1/")) == .direct && AppTab.containing(u("/accounts/activity/")) == .notifications && AppTab.containing(u("/notifications/")) == .notifications && AppTab.containing(u("/friend/")) == nil)
    check("главная страница раздела", AppTab.direct.isRoot(u("/direct/inbox/")) && !AppTab.direct.isRoot(u("/direct/t/1/")) && AppTab.feed.isRoot(u("/")) && !AppTab.feed.isRoot(u("/friend/")) && AppTab.notifications.isRoot(u("/notifications/")))
    check("смена раздела с живой страницей: без перезагрузки", TabMove.plan(to: .feed, from: u("/direct/t/1/"), hasLivePage: true) == .history)
    check("смена раздела впервые: ссылкой сайта", TabMove.plan(to: .feed, from: u("/direct/inbox/"), hasLivePage: false) == .link)
    check("из чата тап по Direct ведёт к списку", TabMove.plan(to: .direct, from: u("/direct/t/1/"), hasLivePage: true) == .link)
    check("повторный тап обновляет", TabMove.plan(to: .feed, from: u("/"), hasLivePage: true) == .reload)
    check("с рилса обратно в чат: из истории", TabMove.plan(to: .direct, from: u("/reel/AAAAAAAAAA1/"), hasLivePage: true) == .history)
    let steps = Set(stride(from: 0.0, through: 1.0, by: 0.001).map { LoadingState.step(isLoading: true, progress: $0) })
    check("прогресс: не больше 21 значения за загрузку", steps.count == 21)
    check("после загрузки полоски нет", LoadingState.step(isLoading: false, progress: 0.7) == nil)
    check("прогресс в границах", LoadingState.step(isLoading: true, progress: 1.4) == 1 && LoadingState.step(isLoading: true, progress: -1) == 0)
    check("tel: показан целиком, хост не подменяет схему", URLPolicy.displayName(URL(string: "tel://instagram.com/+123")!) == "tel://instagram.com/+123")
    check("mailto: показан целиком", URLPolicy.displayName(URL(string: "mailto:a@b.c")!) == "mailto:a@b.c")
    let twice = URL(string: "https://l.instagram.com/?u=https%3A%2F%2Fgood.com&u=https%3A%2F%2Fevil.com")!
    check("два адреса в обёртке: показываем саму обёртку", URLPolicy.displayName(twice) == "l.instagram.com")
}

/// Считает, чем занят скрипт приложения: обходы текста и блокирующие обработчики.
let spy = """
(()=>{window.__spy={walks:[],calls:0,active:{}};
const w=Document.prototype.createTreeWalker;Document.prototype.createTreeWalker=function(r,...a){__spy.walks.push(r.nodeName);return w.call(this,r,...a)};
const st=window.setTimeout;window.setTimeout=(f,...a)=>st.call(window,(...x)=>{__spy.calls++;f(...x)},...a);
const add=window.addEventListener,rm=window.removeEventListener;const blocks=(t,o)=>t==='wheel'&&o&&o.passive===false;
window.addEventListener=function(t,f,o){if(blocks(t,o))__spy.active[t]=1;return add.call(window,t,f,o)};
window.removeEventListener=function(t,f,o){if(blocks(t,o))__spy.active[t]=0;return rm.call(window,t,f,o)}})()
"""
@MainActor extension Page {
    convenience init(spied: Bool) { self.init(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
        let c = web.configuration.userContentController; c.removeAllUserScripts()
        c.addUserScript(WKUserScript(source: spy, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)); c.addUserScript(WKUserScript(source: InjectionScript.source(for: ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true)), injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)) }
    func own(_ s: String) async -> Any? { do { return try await web.evaluateJavaScript(s, in: nil, contentWorld: .defaultClient) } catch { print("  own js error \(error)"); return nil } }
}

@MainActor func observerTests() async {
    let p = Page(spied: true)
    let early = "<script>new MutationObserver((_,o)=>{const n=document.getElementById('webnav');if(n&&n.lastElementChild&&n.querySelector('a[href=\"/me/\"]')){window.early=getComputedStyle(n).display;o.disconnect()}}).observe(document,{childList:true,subtree:true})</script>"
    await p.load(feed.replacingOccurrences(of: "<body", with: early + "<body"), "https://www.instagram.com/")
    check("панель сайта спрятана CSS сразу, до прохода скрипта", (await p.js("window.early")) as? String == "none")
    _ = await p.own("__spy.walks=[];__spy.calls=0;1"); await p.pause(2)
    check("молчащая страница: скрипт не просыпается", (await p.own("__spy.calls")) as? Int == 0)
    _ = await p.js("document.querySelector('#friend p').append(document.createTextNode('new like'));document.getElementById('friend2').insertAdjacentHTML('beforeend','<div>comment</div>');1"); await p.pause(0.7)
    let walks = (await p.own("__spy.walks.join()")) as? String ?? "?"
    check("изменение в посте: обходим только добавленное (\(walks))", !walks.contains("BODY") && !walks.contains("ARTICLE") && walks.contains("DIV"))
    _ = await p.own("__spy.calls=0;1"); _ = await p.js("window.t=setInterval(()=>{document.getElementById('top').firstChild.data='x';document.getElementById('dm').textContent='dm'+Math.random()},50);1"); await p.pause(2); _ = await p.js("clearInterval(t);1")
    let calls = (await p.own("__spy.calls")) as? Int ?? 99
    check("20 изменений в секунду: не больше 4 проходов в секунду (таймеров \(calls) за 2 с)", calls <= 24)
    // Реклама, которая приехала внутрь уже разобранного поста
    _ = await p.js("document.querySelector('#friend2 div').insertAdjacentHTML('beforeend','<span>Sponsored</span>');1"); await p.pause(0.7)
    let s = await p.shown("friend2"); check("метка рекламы, догруженная в шапку, замечена", !s)

    print("Фильтры без перезагрузки")
    _ = await p.js("window.alive=1")
    let f = { (e: Bool, s: Bool, a: Bool) in InjectionScript.update(to: ContentFilters(hideExplore: e, hideSuggested: s, hideAds: a)) }
    _ = await p.own(f(true, true, false)); await p.pause(0.3)
    check("реклама включена: пост виден", await p.shown("ad")); let sg = await p.shown("sugg"); check("рекомендации по-прежнему скрыты", !sg)
    _ = await p.own(f(false, false, true)); await p.pause(0.3)
    for id in ["sugg", "foll", "block"] { check("рекомендации включены: виден \(id)", await p.shown(id)) }
    let ad = await p.shown("ad"); check("реклама снова скрыта", !ad)
    check("Explore включён: ссылка на хештег живая", (await p.js("getComputedStyle(document.getElementById('tag')).pointerEvents")) as? String == "auto")
    let nv = await p.shown("webnav"); check("панель сайта скрыта и при включённом Explore", !nv)
    _ = await p.own(f(true, true, true)); await p.pause(0.3)
    for id in ["sugg", "foll", "block", "ad"] { let v = await p.shown(id); check("фильтры вернули: скрыт \(id)", !v) }
    check("посты друзей на месте", await p.shown("friend"))
    check("страница не перезагружалась", (await p.js("window.alive")) as? Int == 1 && p.requested.isEmpty)

    print("Переход ссылкой сайта")
    _ = await p.js("document.addEventListener('click',e=>{const a=e.target.closest('a[href=\"/direct/inbox/\"]');if(a){e.preventDefault();history.pushState({},'','/direct/inbox/')}});1")
    let follow = { (paths: [String]) async -> Bool? in try? await p.web.callAsyncJavaScript(InjectionScript.followLink, arguments: ["paths": paths], in: nil, contentWorld: .defaultClient) as? Bool }
    let none = await follow(["/nope/"]); check("ссылки нет: false", none == false)
    let yes = await follow(AppTab.direct.linkPaths); await p.pause(0.2)
    check("ссылка есть: сайт перешёл сам, без загрузки", yes == true && p.web.url?.path == "/direct/inbox" && p.requested.isEmpty)
}

@MainActor func guardTests() async {
    print("Предохранитель панели")
    let p = Page(spied: true)
    let links = (1...20).map { "<p><a href='/u\($0)/'>user \($0)</a> liked your photo</p>" }.joined()
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'><div id='all'><div id='rows'>\(links)</div><div id='bar' style='position:fixed;left:0;right:0;bottom:0;height:50px'><a href='/'>H</a><a href='/explore/'>E</a><a href='/reels/'>R</a><a href='/direct/inbox/'>D</a></div></div></body>", "https://www.instagram.com/notifications/")
    check("страница без main не пропадает целиком", await p.shown("rows"))
    let bar = await p.shown("bar"); check("а панель на ней всё равно скрыта", !bar)
    let wheel = { (what: String, url: String, body: String, want: Int) async in
        await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'>\(body)</body>", url)
        let n = (await p.own("__spy.active.wheel||0")) as? Int; check("wheel: \(what) (\(n ?? -1))", n == want) }
    await wheel("в ленте не висит", "https://www.instagram.com/", "<div style='height:3000px'>feed</div>", 0)
    await wheel("на странице рилса висит ещё до видео", "https://www.instagram.com/reel/AAAAAAAAAA1/", "", 1)
    await wheel("в чате не висит", "https://www.instagram.com/direct/t/5/", "<div style='height:3000px'>chat</div>", 0)
    _ = await p.js("document.body.insertAdjacentHTML('beforeend', `\(viewer(["1", "2"]))`); 1"); await p.pause(0.6)
    check("wheel: рилс открыт, подключён", (await p.own("__spy.active.wheel")) as? Int == 1)
    _ = await p.js("document.getElementById('viewer').remove(); 1"); await p.pause(0.6)
    check("wheel: рилс закрыт, снят", (await p.own("__spy.active.wheel")) as? Int == 0)
}

@MainActor func videoTests() async {
    print("Видео вне экрана")
    let p = Page(spied: true)
    let clip = "data:video/mp4;base64," + (try! Data(contentsOf: URL(fileURLWithPath: "clip.mp4"))).base64EncodedString()
    func vid(_ id: String) -> String { "<div style='height:900px'><video id='\(id)' muted loop playsinline autoplay src='\(clip)' style='width:300px;height:300px'></video></div>" }
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'><main>\(vid("a"))\(vid("b"))\(vid("c"))</main></body>", "https://www.instagram.com/friend/")
    await p.pause(0.8)
    let state = "['a','b','c'].map(i=>document.getElementById(i).paused?0:1).join('')"
    func now() async -> String { (await p.js(state)) as? String ?? "?" }
    let first = await now(); check("играет только видимое (\(first))", first == "100")
    _ = await p.js("scrollTo(0,900);1"); await p.pause(0.6); let second = await now(); check("прокрутили: играет следующее, прежнее на паузе (\(second))", second == "010")
    _ = await p.js("scrollTo(0,0);1"); await p.pause(0.6); let back = await now(); check("вернулись: первое продолжилось (\(back))", back == "100")
    _ = await p.js("document.getElementById('a').pause();1"); _ = await p.js("scrollTo(0,900);1"); await p.pause(0.6); _ = await p.js("scrollTo(0,0);1"); await p.pause(0.6)
    let manual = await now(); check("паузу пользователя не снимаем (\(manual))", manual == "000")
    _ = await p.js("document.getElementById('a').play();1"); await p.pause(0.3)
    _ = await p.js("document.getElementById('c').play();1"); await p.pause(0.8); let forced = await now(); check("запуск за экраном гасится (\(forced))", forced == "100")
    _ = await p.own("Object.defineProperty(document,'hidden',{configurable:true,get:()=>true});document.dispatchEvent(new Event('visibilitychange'));1"); await p.pause(0.3)
    let bg = await now(); check("приложение в фоне: всё на паузе (\(bg))", bg == "000")
    _ = await p.own("delete document.hidden;document.dispatchEvent(new Event('visibilitychange'));1"); await p.pause(0.4)
    let fg = await now(); check("вернулись: продолжилось только видимое (\(fg))", fg == "100")
}
