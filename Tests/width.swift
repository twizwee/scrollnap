import Foundation

/// Просмотрщик из Direct со скриншота: обёртка уже экрана срезает карточку, которая свёрстана на 100vw.
/// Как именно Instagram задаёт ширину, не видно, поэтому проверяем разные способы.
@MainActor func widthTests() async {
    print("Рилс из Direct на всю ширину")
    let p = Page(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
    let card = { (id: String) in "<div id='card\(id)' style='position:relative;width:100vw;height:100%'><video id='v\(id)' style='width:100%;height:100%;object-fit:cover'></video><button id='like\(id)' style='position:absolute;right:16px;top:300px;width:24px'>L</button></div>" }
    let reply = "<div id='reply' style='position:absolute;left:10px;right:10px;bottom:10px;height:44px'><textarea style='width:100%'></textarea></div>"
    let H = 640 // обёртка 360 из 390, как на скриншоте
    let W = H * 9 / 16
    func box(_ style: String, _ inner: String) -> String { "<div id='box' style='overflow:hidden;\(style)'>\(inner)</div>" }
    let shell = { (style: String, inner: String) in "<div id='viewer' style='position:fixed;inset:0;background:#000;\(style)'>\(inner)\(reply)</div>" }
    let list = "<div id='list' style='height:100%;overflow-y:scroll'><div id='i1' style='height:100%'>\(card("1"))</div><div id='i2' style='height:100%'>\(card("2"))</div></div>"
    let cases: [(String, String)] = [
        ("aspect-ratio от высоты", shell("", box("height:\(H)px;aspect-ratio:9/16", list))),
        ("ширина в пикселях", shell("", box("height:\(H)px;width:\(W)px", list))),
        ("max-width", shell("", box("height:\(H)px;max-width:\(W)px", list))),
        ("flex по центру", shell("display:flex;flex-direction:column;align-items:center", box("height:\(H)px;width:\(W)px;flex:none", list))),
        ("высота от ширины", shell("", box("width:\(W)px;aspect-ratio:9/16", "<div style='height:\(H)px'>\(list)</div>"))),
        ("clip-path по обёртке", shell("", "<div id='box' style='height:\(H)px;width:\(W)px;clip-path:inset(0 round 8px)'>\(list)</div>")),
        ("обёртка на каждом рилсе", shell("", "<div id='list' style='height:\(H)px;overflow-y:scroll'>" + ["1", "2"].map { "<div id='\($0 == "1" ? "box" : "box2")' style='height:100%;aspect-ratio:9/16;overflow:hidden'>\(card($0))</div>" }.joined() + "</div>")),
    ]
    let seen = "(()=>{const b=document.getElementById('box').getBoundingClientRect(),l=document.getElementById('like1').getBoundingClientRect(),v=document.getElementById('v1').getBoundingClientRect();return [b.left,b.width,b.height,l.right<=b.right&&l.right<=innerWidth?1:0,v.left,v.width].map(Math.round).join(',')})()"
    await withTaskGroup(of: Void.self) { group in
        for (name, html) in cases {
            group.addTask { @MainActor in
                let q = Page(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
                await q.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'><p>chat</p></body>", "https://www.instagram.com/direct/t/9/")
                _ = await q.js("document.body.insertAdjacentHTML('beforeend', `\(html)`); 1"); await q.pause(0.7)
                let got = (await q.js(seen)) as? String ?? "?"
                check("\(name): вся ширина, высота прежняя (\(got))", got == "0,390,\(H),1,0,390")
                let hiddenNext = await q.shown("v2"); check("\(name): соседний рилс скрыт", !hiddenNext)
                _ = await q.js("document.getElementById('viewer').style.display='none'; document.body.append('x'); 1"); await q.pause(0.6)
                check("\(name): после закрытия стили сняты", (await q.js("document.querySelectorAll('[style*=\"100vw !important\"]').length")) as? Int == 0)
            }
        }
    }
    // Замок в растянутом просмотрщике.
    let z = Page(ContentFilters(hideExplore: true, hideSuggested: true, hideAds: true))
    await z.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'></body>", "https://www.instagram.com/direct/t/9/")
    _ = await z.js("document.body.insertAdjacentHTML('beforeend', `\(cases[0].1)`); 1")
    _ = await z.js("""
    window.moves=0;document.getElementById('viewer').addEventListener('pointermove',()=>moves++);
    window.swipe=(id,a,b)=>{moves=0;const e=document.getElementById(id);const f=(t,y)=>e.dispatchEvent(new PointerEvent(t,{bubbles:true,cancelable:true,pointerId:5,pointerType:'touch',isPrimary:true,clientX:200,clientY:y}));f('pointerdown',a);for(let i=1;i<=8;i++)f('pointermove',a+(b-a)*i/8);f('pointerup',b);return moves};1
    """)
    await z.pause(1.2)
    for (n, a, b) in [("вверх", 500, 100), ("вниз", 100, 500)] { check("растянутый рилс: свайп \(n) не доходит до страницы", (await z.js("swipe('v1',\(a),\(b))")) as? Int == 0) }
    check("растянутый рилс: свайп с кнопки тоже", (await z.js("swipe('like1',500,100)")) as? Int == 0)
    _ = await z.js("document.getElementById('list').scrollTo(0,\(H)); 1"); await z.pause(0.8)
    check("растянутый рилс: скриптом не перелистнуть", (await z.js("document.getElementById('list').scrollTop")) as? Double == 0)
    _ = await z.js("document.body.insertAdjacentHTML('beforeend', `\(sheet)`); 1"); await z.pause(0.5)
    check("растянутый рилс: комментарии листаются", ((await z.js("swipe('comments',500,300);(()=>{const e=new WheelEvent('wheel',{deltaY:200,bubbles:true,cancelable:true});document.getElementById('comments').dispatchEvent(e);return e.defaultPrevented?0:1})()")) as? Int) == 1)
    check("растянутый рилс: строка ответа принимает фокус", (await z.js("(()=>{document.getElementById('sheet').remove();const t=document.querySelector('#reply textarea');t.focus();return document.activeElement===t})()")) as? Bool == true)

    // Обёртка сузилась уже после открытия, без изменений в DOM.
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'></body>", "https://www.instagram.com/direct/t/9/")
    _ = await p.js("document.body.insertAdjacentHTML('beforeend', `\(shell("", box("height:\(H)px", list)))`); 1"); await p.pause(0.7)
    check("полная ширина: обёртку не трогаем", (await p.js("document.getElementById('box').style.minWidth")) as? String == "")
    _ = await p.js("document.getElementById('box').style.width='\(W)px'; 1"); await p.pause(0.7)
    let late = (await p.js(seen)) as? String ?? "?"
    check("обёртка сузилась позже: тоже вся ширина (\(late))", late == "0,390,\(H),1,0,390")
    // Обёртка, которая после расширения уехала бы за край: оставляем как было.
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'></body>", "https://www.instagram.com/direct/t/9/")
    _ = await p.js("document.body.insertAdjacentHTML('beforeend', `\(shell("", box("position:absolute;left:40px;height:600px;width:337px", "<div style='height:100%'><video id='v1' style='width:337px;height:600px'></video><button id='like1'>L</button></div>")))`); 1"); await p.pause(0.7)
    check("сдвинутую обёртку за край не выталкиваем", (await p.js("(()=>{const r=document.getElementById('box').getBoundingClientRect();return [r.left,r.width].join()})()")) as? String == "40,337")
    // Видео в обычном посте не растягиваем.
    await p.load("<!doctype html><meta name=viewport content='width=device-width'><body style='margin:0'><main id='box' style='width:340px'><video id='v1' style='width:340px;height:480px;display:block'></video><div style='height:2000px'>c</div></main></body>", "https://www.instagram.com/p/AAAAAAAAAA1/")
    check("страница поста не меняется", (await p.js("document.getElementById('box').getBoundingClientRect().width")) as? Double == 340)
}
