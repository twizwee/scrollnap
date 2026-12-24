import Foundation

func gateTests() {
    print("Политика одного рилса")
    let u = { (s: String) in URL(string: "https://www.instagram.com" + s)! }
    let A = "AAAAAAAAAA1", B = "BBBBBBBBBB2"
    let chat = u("/direct/t/123/"), onReel = "/reel/\(A)/"
    var g = ReelGate()
    func v(_ to: String, from: String = "/direct/t/123/", explore: Bool = true) -> ReelGate.Verdict { g.verdict(for: u(to), from: u(from), blockExplore: explore) }
    check("/reels/ заблокирован", v("/reels/") == .blocked)
    check("/explore/ заблокирован", v("/explore/") == .blocked)
    check("/reels/audio/ID заблокирован", v("/reels/audio/1234567890123/") == .blocked)
    check("вкладка Reels профиля заблокирована", v("/friend/reels/") == .blocked)
    for from in ["/direct/t/123/", "/friend/", "/"] { check("первый рилс разрешён из \(from)", v(onReel, from: from) == .allow) }
    check("первый /reels/ID разрешён", v("/reels/\(A)/") == .allow)
    check("из Explore рилс не открыть", v(onReel, from: "/explore/", explore: false) == .blocked)
    check("ссылка «Поделиться» пропускается", v("/share/reel/\(A)/") == .allow)
    g.didMove(to: u(onReel), from: chat)
    check("ID и страница-источник сохранены", g.reel == u(onReel) && g.origin == chat)
    for s in ["/reel/\(B)/", "/reels/\(B)/", "/friend/reel/\(B)/", "/share/reel/\(B)/", "/reel/\(A.lowercased())/"] { check("второй рилс заблокирован: \(s)", v(s, from: onReel) == .nextReel) }
    for s in ["/reels/", "/explore/"] { check("\(s) заблокирован при открытом рилсе", v(s, from: onReel) == .blocked) }
    check("тот же ID в другой форме разрешён", v("/reels/\(A)/?x=1", from: onReel) == .allow)
    g.didMove(to: u("/reels/\(A)/"), from: u(onReel))
    check("смена формы адреса не меняет источник", g.origin == chat)
    g.didMove(to: u("/p/\(A)/comments/"), from: u(onReel))
    check("комментарии не сбрасывают рилс", v("/reel/\(B)/", from: "/p/\(A)/comments/") == .nextReel)
    g.didMove(to: chat, from: u(onReel))
    check("возврат в Direct сбрасывает ID", g.reel == nil && g.origin == nil)
    check("после возврата новый рилс разрешён", v("/reel/\(B)/") == .allow)
    check("facebook reel закрыт", g.verdict(for: URL(string: "https://www.facebook.com/reel/1234567890123")!, from: chat, blockExplore: true) == .blocked)
}

/// Макет по мотивам настоящей листалки: fixed-блок с overflow-y: scroll, внутри видео во весь экран.
func items(_ ids: [String]) -> String {
    ids.map { "<div id='item\($0)' style='height:760px;position:relative'><video id='v\($0)' style='width:100%;height:100%'></video><a id='author\($0)' href='/user\($0)/reels/' style='position:absolute;bottom:0'>user\($0)</a><button id='like\($0)' onclick='window.liked=1' style='position:absolute;right:0;top:300px'>Like</button><div id='cap\($0)' style='position:absolute;bottom:40px;height:40px;overflow-y:auto'><div style='height:300px'>caption</div></div></div>" }.joined()
}
func viewer(_ ids: [String]) -> String { "<div id='viewer' style='position:fixed;inset:0;overflow-y:scroll;background:#000'><div id='list'>\(items(ids))</div></div>" }
let sheet = "<div id='sheet' role='dialog' style='position:fixed;left:0;right:0;bottom:0;height:400px;background:#fff'><div id='comments' style='height:350px;overflow-y:auto'>" + (1...60).map { "<p>comment \($0)</p>" }.joined() + "</div><textarea></textarea></div>"

@MainActor func reelTests() async {
    print("Листалка поверх чата, адрес не меняется")
    let p = Page(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
    func wheel(_ id: String) async -> Bool { (await p.js("(()=>{const e=new WheelEvent('wheel',{deltaY:300,bubbles:true,cancelable:true});document.getElementById('\(id)').dispatchEvent(e);return e.defaultPrevented})()")) as? Bool ?? false }
    func add(_ html: String, to id: String = "") async { _ = await p.js("\(id.isEmpty ? "document.body" : "document.getElementById('\(id)')").insertAdjacentHTML('beforeend', `\(html)`); 1") }
    func number(_ js: String) async -> Double { (await p.js(js)) as? Double ?? -1 }
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'><div id='thread' style='height:600px;overflow-y:auto'><div style='height:3000px'><video id='small' style='width:200px;height:350px'></video><a id='sent' href='/reels/AAAAAAAAAA1/'>reel</a></div></div></body>", "https://www.instagram.com/direct/t/1/")
    check("присланный рилс в чате виден", await p.shown("sent"))
    let chatLocked = await wheel("small"); check("чат с превью видео листается", !chatLocked)
    await add(viewer(["1"])); await p.pause(1.2)
    await add(items(["2", "3"]), to: "list"); await p.pause(1)
    check("разрешённый рилс виден", await p.shown("v1"))
    for id in ["v2", "v3", "like2"] { let s = await p.shown(id); check("соседний рилс скрыт: \(id)", !s) }
    for id in ["v1", "like1"] { check("прокрутка закрыта: \(id)", await wheel(id)) }
    let cap = await wheel("cap1"); check("длинная подпись листается", !cap)
    check("overflow закрыт", (await p.js("getComputedStyle(document.getElementById('viewer')).overflowY")) as? String == "hidden")
    _ = await p.js("document.getElementById('viewer').scrollTo(0, 760); 1"); await p.pause(0.6)
    check("скрипт сайта не может перелистнуть", await number("document.getElementById('viewer').scrollTop") == 0)
    check("тост запрошен", p.requested.contains("noreels://next-reel"))
    check("пользователь остался в чате", !p.requested.contains { $0.contains("/direct/inbox/") })
    _ = await p.js("document.getElementById('like1').click(); 1")
    check("лайк нажимается", (await p.js("window.liked===1")) as? Bool == true)
    await add(sheet); await p.pause(0.5)
    let comments = await wheel("comments"); check("комментарии листаются", !comments)
    _ = await p.js("document.getElementById('comments').scrollTop=500; 1"); await p.pause(0.5)
    check("прокрутка комментариев не откатывается", await number("document.getElementById('comments').scrollTop") == 500)
    check("под комментариями рилс заперт", await wheel("v1"))
    _ = await p.js("document.getElementById('sheet').remove(); 1"); p.requested = []
    _ = await p.js("document.getElementById('author1').click(); 1"); await p.pause(0.3)
    check("автор ведёт в профиль, а не в его Reels", p.requested == ["https://www.instagram.com/user1/"])
    _ = await p.js("document.getElementById('viewer').remove(); 1"); await p.pause(0.6)
    let after = await wheel("small"); check("после закрытия чат снова листается", !after)
    await add(viewer(["4", "5"])); await p.pause(0.6)
    check("следующий присланный рилс открывается", await p.shown("v4"))
    check("и тоже заперт", await wheel("v4"))
    await p.pause(0.6); p.requested = []
    _ = await p.js("document.getElementById('item4').remove(); 1"); await p.pause(1)
    check("рилс подменили: уходим в Direct", p.requested.contains("https://www.instagram.com/direct/inbox/"))

    print("Листалка, которая двигается по pointermove, как настоящая")
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'></body>", "https://www.instagram.com/direct/t/2/")
    await add(viewer(["1", "2"]))
    _ = await p.js("""
    window.seen={move:0,up:0,cancel:0,click:0};const w=document.getElementById('viewer');
    for(const [t,k] of [['pointermove','move'],['pointerup','up'],['pointercancel','cancel'],['click','click']])w.addEventListener(t,()=>seen[k]++);
    window.gesture=(id,pts)=>{seen={move:0,up:0,cancel:0,click:0};const e=document.getElementById(id);const f=(t,x,y)=>e.dispatchEvent(new PointerEvent(t,{bubbles:true,cancelable:true,pointerId:7,pointerType:'touch',isPrimary:true,clientX:x,clientY:y}));
      f('pointerdown',...pts[0]);for(const q of pts.slice(1))f('pointermove',...q);f('pointerup',...pts[pts.length-1]);return JSON.stringify(seen)};1
    """)
    await p.pause(0.6)
    func gesture(_ id: String, _ points: String) async -> String { (await p.js("gesture('\(id)',\(points))")) as? String ?? "?" }
    let blocked = #"{"move":0,"up":0,"cancel":1,"click":0}"#
    check("вертикальный жест до страницы не доходит", await gesture("v1", "[[200,600],[200,597],[201,560],[201,300]]") == blocked)
    check("жест вниз тоже", await gesture("v1", "[[200,200],[200,240],[200,600]]") == blocked)
    check("жест с кнопки тоже", await gesture("like1", "[[200,600],[200,500]]") == blocked)
    let sneaky = await gesture("v1", "[[100,600],[140,598],[180,590],[185,400],[185,200]]")
    check("сначала вбок, потом вверх: обрывается", sneaky == #"{"move":2,"up":0,"cancel":1,"click":0}"#)
    check("тап с дрожанием пальца проходит", await gesture("v1", "[[200,600],[201,603]]") == #"{"move":0,"up":1,"cancel":0,"click":0}"#)
    check("горизонтальный жест проходит", await gesture("v1", "[[300,600],[250,604],[150,610]]") == #"{"move":2,"up":1,"cancel":0,"click":0}"#)
    check("подпись можно листать пальцем", await gesture("cap1", "[[200,600],[200,560]]") == #"{"move":1,"up":1,"cancel":0,"click":0}"#)

    print("Страница поста с комментариями под видео")
    let comment = (1...40).map { "<p>c\($0)</p>" }.joined()
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'><main><video id='pv' style='width:390px;height:480px;display:block'></video><div id='pc'>\(comment)</div><div id='more'><div>More posts from <a href='/friend/'>friend</a></div><a href='/p/CCCCCCCCCC3/'>1</a><a href='/reel/DDDDDDDDDD4/'>2</a></div></main></body>", "https://www.instagram.com/reel/AAAAAAAAAA1/")
    let pc = await wheel("pc"); check("комментарии под видео листаются", !pc)
    let more = await p.shown("more"); check("блок «More posts from» скрыт", !more)
    check("видео на месте", await p.shown("pv"))
    p.requested = []
    _ = await p.js("document.querySelector('a[href*=DDDDDDDDDD4]').click(); 1"); await p.pause(0.4)
    check("тап по соседнему рилсу отклонён", p.requested == ["noreels://next-reel"])
}

@MainActor func liveReelTests() async {
    print("Настоящая листалка Instagram, публичный рилс без входа")
    let p = Page(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
    await p.open("https://www.instagram.com/reels/Chunk8-jurw/")
    let find = "const vs=[...document.querySelectorAll('video')];let s=vs[0];while(s&&s.parentElement&&getComputedStyle(s).position!=='fixed')s=s.parentElement;"
    let count = (await p.js("document.querySelectorAll('video').length")) as? Int ?? 0
    print("  видео в листалке:", count)
    check("листалка загрузилась", count >= 2)
    check("прокрутка закрыта", (await p.js("(()=>{\(find)return getComputedStyle(s).overflowY})()")) as? String == "hidden")
    check("виден только первый рилс", (await p.js("(()=>{\(find)return vs.filter(v=>getComputedStyle(v).visibility==='visible').length})()")) as? Int == 1)
    _ = await p.js("(()=>{\(find)s.scrollTo(0,760)})(); 1"); await p.pause(1)
    check("перелистнуть скриптом нельзя", (await p.js("(()=>{\(find)return s.scrollTop})()")) as? Double == 0)
    check("адрес прежний", p.web.url?.path == "/reels/Chunk8-jurw")
    check("автор виден", (await p.js("(()=>{const a=document.querySelector('a[href=\"/instagram/reels/\"]');return !!a&&a.getBoundingClientRect().height>0})()")) as? Bool == true)
}
