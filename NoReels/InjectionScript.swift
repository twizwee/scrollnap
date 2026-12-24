import Foundation

struct ContentFilters: Equatable {
    var hideExplore: Bool
    var hideSuggested: Bool
    var hideAds: Bool
}

/// Прячет лишнее в вёрстке Instagram. Статичное (ссылки, иконки, нижняя панель сайта) прячет CSS,
/// JS занят только тем, что подгружается на ходу: реклама, рекомендации, видео.
/// Скрипт не читает поля ввода и не передаёт данные в приложение: обратного канала (message handler) нет.
/// Единственный сигнал, nextReelSignal, это постоянный адрес без данных, по нему приложение показывает тост.
/// Когда Instagram меняет вёрстку, править нужно только блок SEL / LABELS / LIMITS.
enum InjectionScript {
    static let nextReelSignal = "noreels://next-reel"

    private static func config(_ filters: ContentFilters) -> String {
        "{ explore: \(filters.hideExplore), suggested: \(filters.hideSuggested), ads: \(filters.hideAds) }"
    }

    /// Меняет фильтры на открытой странице, без перезагрузки.
    static func update(to filters: ContentFilters) -> String {
        "window.noreels && noreels.apply(\(config(filters)))"
    }

    /// Открывает раздел ссылкой самого сайта: Instagram переходит без перезагрузки. false: такой ссылки нет.
    static let followLink = "return !!window.noreels && noreels.follow(paths)"

    static func source(for filters: ContentFilters) -> String {
        #"""
        (function () {
          'use strict';
          try {
            const isInstagram = (h) => h === 'instagram.com' || h.endsWith('.instagram.com');
            if (!isInstagram(location.hostname)) return;

            let CFG = \#(config(filters));

            // ===== Всё, что зависит от вёрстки Instagram =====
            const SEL = {
              // Ссылки на ленты Reels. Ссылку на один рилс (/reels/ID/) не прячем: её мог прислать друг.
              // В открытом рилсе ссылка на автора тоже ведёт на /username/reels/, там она нужна.
              reelsLinks: 'a[href="/reels"], a[href="/reels/"], a[href^="/reels/?"], a[href^="/reels/audio/"], '
                + 'html:not([data-noreels-reel]) a[href$="/reels/"]',
              nextReelButtons: '[aria-label*="next reel" i], [aria-label*="previous reel" i], '
                + '[aria-label*="следующее видео reels" i], [aria-label*="предыдущее видео reels" i]',
              dialog: '[role="dialog"]',
              reelsIcons: ['Reels'],
              exploreIcons: ['Explore', 'Search and explore', 'Интересное', 'Поиск и интересное'],
              exploreLinks: 'a[href="/explore"], a[href^="/explore/"]:not([href^="/explore/tags/"]):not([href^="/explore/locations/"])',
              // Хештеги и геометки: текст оставляем, ссылку отключаем, иначе из подписей пропадают слова.
              exploreInline: 'a[href^="/explore/tags/"], a[href^="/explore/locations/"]',
              tappable: 'a, button, [role="link"], [role="button"]',
              // Нижняя панель сайта: есть ссылки на Reels и Explore и нет признаков содержимого страницы.
              // В :not(:has(…)) только то, чего не бывает в постах: иначе браузер перепроверяет правило
              // на каждый догруженный пост, и скролл ленты дорожает на треть (замерено).
              webNav: ':is(div, nav, footer):has(a[href="/reels/"]):has(a[href="/explore/"])'
                + ':not(:has(main, [role="main"], h1, input, textarea, [contenteditable="true"], a[href^="/direct/t/"]))',
              webNavHrefs: ['/', '/explore/', '/reels/', '/direct/inbox/'],
              textInput: 'input, textarea, [contenteditable="true"], [role="textbox"]',
              adMarkers: 'a[href*="/ads/about"], [aria-label="Sponsored"], [aria-label="Реклама"]',
              // Если внутри блока есть что-то из этого списка, блок рекомендаций целиком не прячем.
              neverHide: 'body, main, [role="main"], nav, article, time, input, textarea, [contenteditable="true"], a[href^="/stories/"]'
            };
            const LABELS = {
              suggested: new Set([
                'suggested', 'suggested for you', 'suggestions for you', 'suggested posts', 'suggested reels',
                'people you may know', 'рекомендации', 'рекомендации для вас', 'рекомендуемые публикации',
                'рекомендуемые видео reels', 'возможно, вы знакомы'
              ]),
              ads: new Set(['sponsored', 'реклама']),
              follow: new Set(['follow', 'подписаться']),
              // Начало заголовка блока под открытым рилсом.
              related: ['more posts from', 'more from', 'up next', 'related reels', 'suggested reels',
                'more reels', 'другие публикации', 'ещё публикации', 'рекомендуемые видео reels', 'похожие видео reels']
            };
            const LIMITS = {
              navHeight: 110,      // выше этого — уже не нижняя панель
              navLinks: 10,        // больше ссылок или текста — тоже не панель
              navText: 120,
              articleHeader: 120,  // метка рекламы/рекомендации ищется только в шапке поста, не в комментариях
              collapseRun: 6,      // сколько скрытых постов подряд схлопывать (иначе лента грузится бесконечно)
              debounceMs: 120,     // ждём, пока сайт закончит серию изменений
              maxWaitMs: 300,      // но не дольше этого: реклама не должна успеть мелькнуть
              navChecks: 5,        // сколько раз после открытия экрана проверить, что CSS поймал нижнюю панель
              navCheckMs: 500,     // пауза между проверками, каждый раз вдвое длиннее
              retries: 20,         // сколько раз вернуться к метке, вокруг которой блок ещё не догрузился
              offscreenPauses: 3,  // сколько раз подряд гасить видео, которое сайт упорно запускает за экраном
              reelWidth: 0.8,      // доля экрана, с которой видео считается открытым рилсом, а не превью в чате
              reelHeight: 0.6,
              dragStart: 6,        // меньше этого — дрожание пальца при тапе
              dragSlack: 24,       // допустимый вертикальный сдвиг горизонтального жеста
              settleMs: 800        // столько сайт может сам докручивать листалку до нужного рилса при открытии
            };
            // ==================================================

            const safe = (fn) => { try { return fn(); } catch (_) { return undefined; } };
            const norm = (s) => (s || '').replace(/\s+/g, ' ').replace(/^[\s•·]+|[\s•·]+$/g, '').toLowerCase();
            const segments = () => location.pathname.toLowerCase().split('/').filter(Boolean);

            // ID рилса из /reel/ID, /reels/ID, /username/reel/ID и токен из /share/reel/ТОКЕН.
            const reelId = (pathname) => {
              const s = pathname.split('/').filter(Boolean);
              const i = s.slice(0, 2).findIndex((x) => /^reels?$/i.test(x));
              return i >= 0 && /^[A-Za-z0-9_-]{10,}$/.test(s[i + 1] || '') ? s[i + 1] : null;
            };

            // Ленты Reels и Explore. Один рилс по ID сюда не входит: его пускает или отклоняет приложение.
            const isBlocked = (pathname) => {
              if (reelId(pathname)) return false;
              const s = pathname.toLowerCase().split('/').filter(Boolean);
              if (s.slice(0, 2).some((x) => x === 'reel' || x === 'reels')) return true;
              return CFG.explore && s[0] === 'explore';
            };

            // Пометки, по которым прячет CSS. Фильтр выключили: атрибут на <html> снят, всё сразу видно.
            const HTML = document.documentElement;
            const hide = (el, reason = 'always') => el.setAttribute('data-noreels-hidden', reason);

            // Кнопка с иконкой, у которой нет своей ссылки. Без :has: на догрузке постов он заметен (замерено).
            // CSS сразу гасит саму иконку, пустую кнопку вокруг неё потом уберёт checkScreen.
            const icons = (labels) => {
              const button = ':is(button, [role="link"], [role="button"]):not([href])';
              const label = ':is(' + labels.map((x) => '[aria-label="' + x + '" i]').join(', ') + ')';
              return button + label + ', ' + button + ' ' + label;
            };
            const scoped = (scope, selectors) => scope + ' :is(' + selectors + ')';
            const OFF = ' { display: none !important; }';
            const css = [
              SEL.reelsLinks + OFF,
              scoped('html:not([data-noreels-nav-off])', SEL.webNav) + OFF,
              '[data-noreels-hidden="always"], html[data-noreels-explore] [data-noreels-hidden="explore"], article[data-noreels-mode="collapsed"]' + OFF,
              'article[data-noreels-mode="blank"] { visibility: hidden !important; }',
              'html[data-noreels-suggested] [data-noreels-block]' + OFF,
              // В переписке иконки не трогаем: карточка присланного рилса тоже подписана «Reels».
              scoped('html:not([data-noreels-route="direct"])', icons(SEL.reelsIcons)) + OFF,
              scoped('html[data-noreels-explore]:not([data-noreels-route="direct"])', icons(SEL.exploreIcons)) + OFF,
              scoped('html[data-noreels-explore]', SEL.exploreLinks) + OFF,
              scoped('html[data-noreels-explore]', SEL.exploreInline) + ' { pointer-events: none !important; color: inherit !important; }',
              scoped('html:is([data-noreels-reel], [data-noreels-route="reel"])', SEL.nextReelButtons) + OFF
            ].join('\n');

            const style = document.createElement('style');
            style.id = 'noreels-style';
            style.textContent = css;
            const ensureStyle = () => {
              if (!style.isConnected) (document.head || HTML).appendChild(style);
            };

            const flag = (name, on) => HTML.toggleAttribute('data-noreels-' + name, on);
            const applyFlags = () => { flag('explore', CFG.explore); flag('suggested', CFG.suggested); };

            let path = null;
            let route = '';
            let navChecks = 0;
            let nextNavCheck = 0;
            // true: открылся другой экран.
            const readRoute = () => {
              if (location.pathname === path) return false;
              path = location.pathname;
              const s = segments();
              route = reelId(path) ? 'reel'
                : s.length === 0 ? 'feed'
                : s[0] === 'direct' ? 'direct'
                : s[0] === 'notifications' || (s[0] === 'accounts' && s[1] === 'activity') ? 'activity' : 'other';
              HTML.setAttribute('data-noreels-route', route);
              watchWheel(route === 'reel' || !!lock);
              navChecks = LIMITS.navChecks;
              nextNavCheck = 0;
              return true;
            };

            const guardRoute = () => {
              if (!isBlocked(location.pathname)) return false;
              location.replace('/direct/inbox/');
              return true;
            };

            // Дочищаем то, что CSS не умеет: пустые кнопки вокруг погашенных иконок и нижнюю панель, если Instagram
            // поменял вёрстку и CSS её не поймал (ищем по месту на экране).
            // Несколько раз после открытия экрана, не на каждое изменение страницы.
            const checkScreen = () => {
              if (navChecks <= 0 || Date.now() < nextNavCheck) return;
              nextNavCheck = Date.now() + LIMITS.navCheckMs * 2 ** (LIMITS.navChecks - navChecks);
              navChecks -= 1;
              if (route !== 'direct') {
                for (const [labels, reason] of [[SEL.reelsIcons, 'always'], [SEL.exploreIcons, 'explore']]) {
                  for (const icon of document.querySelectorAll(icons(labels))) {
                    const button = icon.closest(SEL.tappable);
                    if (!button.hasAttribute('href')) hide(button, reason);
                  }
                }
              }
              // CSS поймал не панель, а полстраницы: лучше лишняя панель, чем пустой экран.
              const caught = [...document.querySelectorAll(SEL.webNav)];
              if (caught.some((el) => el.querySelectorAll('a[href]').length > LIMITS.navLinks || el.textContent.length > LIMITS.navText)) {
                flag('nav-off', true);
              } else if (caught.length > 0) return; // панель уже спрятана, мерить координаты незачем
              for (const href of SEL.webNavHrefs) {
                for (const link of document.querySelectorAll('a[href="' + href + '"]')) {
                  let found = null;
                  for (let el = link.parentElement; el && el !== document.body; el = el.parentElement) {
                    const r = el.getBoundingClientRect();
                    if (r.height > LIMITS.navHeight) break;
                    if (r.height === 0 || r.bottom < innerHeight - 8 || r.top < innerHeight / 2) continue;
                    const count = SEL.webNavHrefs.filter((h) => el.querySelector('a[href="' + h + '"]')).length;
                    if (count >= 3 && !el.querySelector(SEL.textInput)) found = el;
                  }
                  if (found) { hide(found); navChecks = 0; return; }
                }
              }
            };

            // --- Посты в ленте ---
            const checked = new WeakSet();  // посты, которые уже разобраны целиком
            const verdicts = new WeakMap(); // пост -> { ad, suggested }: только те, где нашлась метка
            const retry = new Map();        // метка -> сколько раз ещё вернуться к ней

            const maxLabel = Math.max(...Object.values(LABELS).flatMap((x) => [...x]).map((x) => x.length)) + 8;

            const eachText = (rootNode, visit) => {
              if (rootNode.nodeType === Node.TEXT_NODE) return visit(rootNode);
              const walker = document.createTreeWalker(rootNode, NodeFilter.SHOW_TEXT);
              for (let node = walker.nextNode(); node; node = walker.nextNode()) visit(node);
            };

            // Метки внутри поста. Размеры здесь не читаем: почти всегда меток нет, и раскладка не нужна.
            const findMarks = (node) => {
              const marks = [];
              if (node.nodeType === Node.ELEMENT_NODE) {
                if (node.matches(SEL.adMarkers)) marks.push({ kind: 'ad', el: node });
                for (const el of node.querySelectorAll(SEL.adMarkers)) marks.push({ kind: 'ad', el });
              }
              eachText(node, (textNode) => {
                if (textNode.nodeValue.length > maxLabel) return;
                const text = norm(textNode.nodeValue);
                const el = textNode.parentElement;
                if (!text || !el) return;
                if (LABELS.ads.has(text)) marks.push({ kind: 'ad', el });
                // Кнопка «Подписаться» в шапке поста: автор не из подписок, значит это рекомендация.
                else if (LABELS.suggested.has(text) || (LABELS.follow.has(text) && el.closest(SEL.tappable))) {
                  marks.push({ kind: 'suggested', el });
                }
              });
              return marks;
            };

            // changes: пост -> что именно в него добавилось. Сначала всё читаем, потом меняем, потом меряем:
            // так на пачку изменений приходится один пересчёт раскладки, а не по одному на пост.
            const checkArticles = (changes) => {
              const found = [];
              for (const [article, nodes] of changes) {
                // Обычный пост второй раз целиком не обходим. Скрытый перепроверяем: в тот же узел мог приехать пост друга.
                const known = verdicts.has(article);
                const marks = (checked.has(article) && !known ? nodes : [article]).flatMap(findMarks);
                checked.add(article);
                if (known || marks.length > 0) found.push({ article, marks });
              }
              for (const { article } of found) article.removeAttribute('data-noreels-mode'); // у скрытого поста нет размеров
              for (const { article, marks } of found) {
                const top = article.getBoundingClientRect().top;
                const verdict = { ad: false, suggested: false };
                for (const { kind, el } of marks) {
                  const r = el.getBoundingClientRect();
                  if (r.height > 0 && r.top - top < LIMITS.articleHeader) verdict[kind] = true;
                  else if (r.height === 0 && !retry.has(el)) retry.set(el, LIMITS.retries); // ещё не отрисован
                }
                if (verdict.ad || verdict.suggested) verdicts.set(article, verdict);
                else verdicts.delete(article);
              }
              layoutArticles();
            };

            // Скрытые подряд посты: первые схлопываем, дальше держим высоту, иначе лента грузится бесконечно.
            const layoutArticles = () => {
              let run = 0;
              for (const article of document.getElementsByTagName('article')) {
                const v = verdicts.get(article);
                const unwanted = v && ((CFG.ads && v.ad) || (CFG.suggested && v.suggested));
                run = unwanted ? run + 1 : 0;
                const mode = !unwanted ? null : run <= LIMITS.collapseRun ? 'collapsed' : 'blank';
                if (article.getAttribute('data-noreels-mode') === mode) continue;
                if (mode) article.setAttribute('data-noreels-mode', mode);
                else article.removeAttribute('data-noreels-mode');
                if (!mode) article.querySelectorAll('video').forEach(resume);
                if (mode === 'blank') article.querySelectorAll('video').forEach(suspend);
              }
            };

            // --- Блоки «Рекомендации для вас» вне постов ---
            const hasFollowButton = (el) => [...el.querySelectorAll('button, [role="button"]')]
              .some((b) => LABELS.follow.has(norm(b.textContent)));

            // Наименьший контейнер с меткой и содержимым. Не уверены — не прячем ничего.
            const suggestedBlock = (label) => {
              for (let el = label; el; el = el.parentElement) {
                if (el.matches(SEL.neverHide) || el.querySelector(SEL.neverHide)) return null;
                if (el.getBoundingClientRect().height > innerHeight * 1.2) return null;
                if (hasFollowButton(el) || el.querySelectorAll('a[href*="/reel"]').length >= 2) return el;
              }
              return null;
            };

            const isRelated = (text) => LABELS.related.some((x) => text.startsWith(x));

            const hideRelated = (label) => {
              for (let el = label; el && el !== document.body; el = el.parentElement) {
                if ((lock && el.contains(lock.video)) || el.matches('main, article') || el.querySelector(SEL.textInput)) return false;
                if (el.querySelectorAll('a[href*="/p/"], a[href*="/reel/"], a[href*="/reels/"]').length >= 2) { hide(el); return true; }
              }
              return false;
            };

            // Метка есть, а блок вокруг неё ещё грузится: вернёмся к ней при следующих изменениях.
            const tryLabel = (el) => {
              const article = route === 'feed' ? el.closest('article') : null;
              if (article) { checkArticles([[article, [el]]]); return verdicts.has(article); }
              if (isRelated(norm(el.textContent)) && (lock || route === 'reel')) return hideRelated(el);
              const block = suggestedBlock(el);
              if (block) block.setAttribute('data-noreels-block', '');
              return !!block;
            };

            const retryLabels = () => {
              for (const [el, left] of [...retry]) {
                if (!el.isConnected || left <= 0) { retry.delete(el); continue; }
                retry.set(el, left - 1);
                if (tryLabel(el)) retry.delete(el);
              }
            };

            const scanLabels = (node) => {
              const wantSuggested = CFG.suggested && (route === 'feed' || route === 'activity');
              const wantRelated = !!lock || route === 'reel';
              if (!wantSuggested && !wantRelated) return;
              eachText(node, (textNode) => {
                if (textNode.nodeValue.length > 60) return;
                const el = textNode.parentElement;
                if (!el || retry.has(el)) return;
                const text = norm(textNode.nodeValue);
                if (!text) return;
                const hit = (wantRelated && isRelated(text))
                  || (wantSuggested && LABELS.suggested.has(text) && !el.closest('article'));
                if (hit && !tryLabel(el)) retry.set(el, LIMITS.retries);
              });
            };

            // --- Видео вне экрана ---
            // Гасим то, что ушло за экран или играет в свёрнутом приложении. Возобновляем только то,
            // что погасили сами, и только если оно снова видно. Паузу пользователя не трогаем.
            const videos = new WeakMap(); // видео -> { visible: true | false | null (ещё не знаем), suspended, forced }

            // Звонки (srcObject), «картинка в картинке» и полный экран живут по своим правилам.
            const isManaged = (v) => !v.srcObject && document.pictureInPictureElement !== v
              && (!v.webkitPresentationMode || v.webkitPresentationMode === 'inline');

            const suspend = (v) => {
              const state = videos.get(v);
              if (!state || v.paused || v.ended || !isManaged(v)) return;
              state.suspended = true;
              v.pause();
            };

            const resume = (v) => {
              const state = videos.get(v);
              if (!state || !state.suspended || !state.visible || document.hidden) return;
              if (v.closest('article[data-noreels-mode]')) return;
              if (lock && lock.strict && v !== lock.video && lock.scroller.contains(v) && !lock.item.contains(v)) return;
              state.suspended = false;
              if (v.paused) Promise.resolve(v.play()).catch(() => {});
            };

            const visibility = new IntersectionObserver((entries) => safe(() => {
              for (const { target, isIntersecting } of entries) {
                const state = videos.get(target);
                if (!state) continue;
                state.visible = isIntersecting;
                state.forced = 0;
                if (isIntersecting) resume(target); else suspend(target);
              }
              guardSoon();
            }));
            const videoSizes = new ResizeObserver(() => guardSoon());

            const watchVideo = (v) => {
              if (videos.has(v)) return;
              videos.set(v, { visible: null, suspended: false, forced: 0 });
              visibility.observe(v);
              videoSizes.observe(v);
            };

            document.addEventListener('visibilitychange', () => safe(() => {
              document.querySelectorAll('video').forEach(document.hidden ? suspend : resume);
            }));

            // --- Режим одного рилса ---
            // Листалка Reels может открыться поверх чата без смены адреса, поэтому замок держится на самом видео:
            // первое видео во весь экран разрешено, прокрутка к соседним закрыта.
            let lock = null; // { video, item, scroller, top, offset, key, id, strict, at, hidden, widened, sizes }
            let lastSignal = 0;

            const root = () => document.scrollingElement || document.documentElement;

            const reelVideos = (scope) => [...scope.querySelectorAll('video')].filter((v) => {
              const r = v.getBoundingClientRect();
              const minHeight = reelId(location.pathname) ? 0.2 : LIMITS.reelHeight;
              return r.width >= innerWidth * LIMITS.reelWidth && r.height >= innerHeight * minHeight;
            });

            // Рилс, который сейчас на экране: видео, занимающее его середину.
            const activeReel = () => {
              const s = segments();
              if (s[0] === 'stories') return null;
              return reelVideos(document).find((v) => {
                const r = v.getBoundingClientRect();
                if (r.top > innerHeight / 2 || r.bottom < innerHeight / 2) return false;
                if (s.length > 0) return true;
                // В ленте видео внутри постов обычные, листалка там бывает только поверх страницы.
                if (v.closest('article')) return false;
                for (let el = v; el; el = el.parentElement) {
                  if (getComputedStyle(el).position === 'fixed') return true;
                }
                return false;
              }) || null;
            };

            const isScroller = (el) => /auto|scroll/.test(getComputedStyle(el).overflowY);

            const scrollerOf = (video) => {
              for (let el = video.parentElement; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
                if (isScroller(el) && el.clientHeight >= innerHeight * 0.5) return el;
              }
              return root();
            };

            // Самый крупный блок вокруг видео, в котором нет других рилсов.
            const itemOf = (video, scroller) => {
              let item = video;
              while (item.parentElement && item.parentElement !== scroller && item.parentElement !== document.body
                && item.parentElement.getBoundingClientRect().height <= innerHeight * 1.3
                && reelVideos(item.parentElement).length <= 1) item = item.parentElement;
              return item;
            };

            const mediaKey = (video) => {
              const src = video.currentSrc || video.src || '';
              return src.startsWith('http') ? new URL(src).pathname : '';
            };

            // Плеер пересоздан, но рилс прежний: тот же блок, в нём по-прежнему одно видео, и файл не другой.
            const isSameReel = (video) => lock.item.contains(video)
              && reelVideos(lock.item).length === 1
              && lock.item.getBoundingClientRect().height <= innerHeight * 1.3
              && (!lock.key || !mediaKey(video) || lock.key === mediaKey(video));

            const contentOffset = (video, scroller) => video.getBoundingClientRect().top + scroller.scrollTop;

            const scrollTargets = (scroller) => scroller === root() ? [document.documentElement, document.body] : [scroller];

            const signalNextReel = () => {
              if (Date.now() - lastSignal < 1500) return;
              lastSignal = Date.now();
              location.href = '\#(nextReelSignal)';
            };

            // Обёртки видео, от внешней к внутренней.
            const wrappersOf = (video) => {
              const list = [];
              for (let el = video.parentElement; el && el !== document.body && el !== document.documentElement; el = el.parentElement) list.unshift(el);
              return list;
            };

            const unwiden = (el) => {
              el.style.removeProperty('min-width');
              el.style.removeProperty('max-height');
            };

            // Просмотрщик в Direct считает ширину от высоты (9:16). Нижние панели высоту уменьшают, обёртка
            // выходит уже экрана и срезает кнопки справа. Растягиваем её на всю ширину, высоту не меняем.
            const widenReel = () => {
              if (!lock.video.isConnected) return;
              for (const el of wrappersOf(lock.video)) {
                const was = el.getBoundingClientRect();
                if (was.height < innerHeight / 2 || was.width < innerWidth / 2 || was.width >= innerWidth - 1) continue;
                el.style.setProperty('min-width', '100vw', 'important');
                if (el.getBoundingClientRect().height > was.height + 1) {
                  el.style.setProperty('max-height', was.height + 'px', 'important');
                }
                const now = el.getBoundingClientRect();
                if (now.left < -1 || now.right > innerWidth + 1) unwiden(el); // уехала бы за край: оставляем как было
                else lock.widened.add(el);
              }
            };

            const releaseReel = () => {
              if (!lock) return;
              for (const el of scrollTargets(lock.scroller)) {
                el.style.removeProperty('overflow-y');
                el.style.removeProperty('touch-action');
              }
              for (const el of lock.hidden) el.style.removeProperty('visibility');
              for (const el of lock.widened) unwiden(el);
              lock.sizes.disconnect();
              flag('reel', false);
              lock = null;
              watchWheel(route === 'reel');
            };

            const lockReel = (video) => {
              releaseReel();
              const scroller = scrollerOf(video);
              const item = itemOf(video, scroller);
              const link = [...item.querySelectorAll('a[href]')].map((a) => reelId(a.pathname)).find(Boolean);
              lock = {
                video, item, scroller, top: scroller.scrollTop, offset: contentOffset(video, scroller),
                key: mediaKey(video), id: reelId(location.pathname) || link || null, strict: false, at: Date.now(), hidden: new Set(),
                widened: new Set(), sizes: new ResizeObserver(() => guardSoon())
              };
              for (const el of wrappersOf(video)) lock.sizes.observe(el);
              flag('reel', true);
              watchWheel(true);
              scanLabels(document.body);
            };

            // Вернуть прокрутку на разрешённый рилс. Если сайт добавил блоки выше, учитываем сдвиг.
            const restoreReel = () => {
              let top = lock.top;
              if (lock.video.isConnected) {
                const shift = contentOffset(lock.video, lock.scroller) - lock.offset;
                if (Math.abs(shift) > innerHeight / 2) top += shift;
              }
              if (Math.abs(lock.scroller.scrollTop - top) > 1) lock.scroller.scrollTo({ top, behavior: 'instant' });
            };

            const rejectReel = (video) => {
              video.pause();
              restoreReel();
              signalNextReel();
              const expected = lock;
              setTimeout(() => safe(() => {
                if (lock !== expected) return;
                const active = activeReel();
                if (active && active !== lock.video && !isSameReel(active)) location.replace('/direct/inbox/'); // удержать не вышло
              }), 300);
            };

            const isGone = (el) => !el.isConnected || (el !== root() && el.getBoundingClientRect().height === 0);

            const guardReel = () => {
              const active = activeReel();
              if (lock && (isGone(lock.scroller) || (isGone(lock.item) && !active))) releaseReel();
              if (!lock) {
                if (!active) return;
                lockReel(active);
              } else if (active && active !== lock.video) {
                if (isSameReel(active)) lock.video = active; // тот же рилс, плеер пересоздан
                else if (Date.now() - lock.at < LIMITS.settleMs) lockReel(active);
                else return rejectReel(active);
              }

              // Список мог дорасти: сужаем блок, чтобы соседние рилсы в него не попадали.
              if (lock.video.isConnected) lock.item = itemOf(lock.video, lock.scroller);
              const others = reelVideos(lock.scroller).filter((v) => !lock.item.contains(v));
              lock.strict = lock.strict || lock.scroller !== root() || others.length > 0
                || lock.video.getBoundingClientRect().height >= innerHeight * 0.85;
              if (!lock.strict) return;
              safe(widenReel);
              for (const el of scrollTargets(lock.scroller)) {
                el.style.setProperty('overflow-y', 'hidden', 'important');
                el.style.setProperty('touch-action', 'pan-x', 'important');
              }
              for (const video of others) {
                video.pause();
                const item = itemOf(video, lock.scroller);
                if (item.contains(lock.video)) continue;
                item.style.setProperty('visibility', 'hidden', 'important');
                lock.hidden.add(item);
              }
            };

            let guardTimer = null;
            const guardSoon = () => {
              if (guardTimer === null) guardTimer = setTimeout(() => { guardTimer = null; safe(guardReel); }, 0);
            };

            // Комментарии и прочие окна поверх рилса листаются свободно: в них нет самого видео.
            const scrollsFreely = (target) => {
              if (!lock) return !reelId(location.pathname) || document.querySelector('video') !== null
                || segments().includes('comments');
              if (!lock.strict) return true;
              if (lock.scroller !== root() && !lock.scroller.contains(target)) return true; // окно вне листалки
              for (let el = target instanceof Element ? target : null; el && el !== document.body; el = el.parentElement) {
                if (el.contains(lock.video) || reelVideos(el).length > 0) return false;
                if (el.matches(SEL.dialog)) return true;
                if (isScroller(el) && el.scrollHeight > el.clientHeight + 1) {
                  el.style.setProperty('overscroll-behavior-y', 'contain'); // край списка не тянет рилс за собой
                  return true;
                }
              }
              return false;
            };

            const stop = (event) => {
              if (event.cancelable) event.preventDefault();
              event.stopImmediatePropagation();
            };

            // Instagram листает рилсы сам, по pointermove, а не прокруткой браузера. Поэтому вертикальный жест
            // целиком прячем от страницы. Тапы и горизонтальные жесты проходят.
            const gestures = new Map(); // pointerId -> { x, y, blocked }
            let swallowTouch = false;

            window.addEventListener('pointerdown', (event) => safe(() => {
              safe(guardReel);
              if (scrollsFreely(event.target)) gestures.delete(event.pointerId);
              else gestures.set(event.pointerId, { x: event.clientX, y: event.clientY, blocked: false });
            }), true);
            window.addEventListener('pointermove', (event) => safe(() => {
              const gesture = gestures.get(event.pointerId);
              if (!gesture) return;
              if (!gesture.blocked) {
                const dx = Math.abs(event.clientX - gesture.x);
                const dy = Math.abs(event.clientY - gesture.y);
                if (Math.max(dx, dy) >= LIMITS.dragStart) {
                  if (dy < dx && dy < LIMITS.dragSlack) return;
                  gesture.blocked = swallowTouch = true;
                  // Страница уже видела pointerdown: завершаем жест, чтобы ничего не залипло.
                  event.target.dispatchEvent(new PointerEvent('pointercancel', {
                    bubbles: true, pointerId: event.pointerId, pointerType: event.pointerType,
                    isPrimary: event.isPrimary, clientX: gesture.x, clientY: gesture.y
                  }));
                }
              }
              stop(event);
            }), true);
            window.addEventListener('pointerup', (event) => safe(() => {
              const gesture = gestures.get(event.pointerId);
              gestures.delete(event.pointerId);
              if (gesture && gesture.blocked) stop(event);
            }), true);
            window.addEventListener('pointercancel', (event) => {
              if (event.isTrusted) gestures.delete(event.pointerId);
            }, true);

            window.addEventListener('touchstart', (event) => {
              if (event.touches.length === 1) swallowTouch = false;
            }, { capture: true, passive: true });
            window.addEventListener('touchmove', (event) => safe(() => {
              if (swallowTouch) stop(event);
              else if (!lock && gestures.size > 0 && event.cancelable) event.preventDefault(); // рилс ещё грузится
            }), { capture: true, passive: false });
            window.addEventListener('touchend', (event) => safe(() => {
              if (swallowTouch) stop(event);
            }), { capture: true, passive: false });
            // Мышь и трекпад. Пока такой обработчик висит, WebKit на каждое изменение страницы пересчитывает
            // области событий (+20 млн инструкций/с, замерено), поэтому держим его только при открытом рилсе.
            const onWheel = (event) => safe(() => {
              safe(guardReel);
              if (Math.abs(event.deltaY) > Math.abs(event.deltaX) && !scrollsFreely(event.target)) stop(event);
            });
            const watchWheel = (on) => {
              (on ? window.addEventListener : window.removeEventListener).call(window, 'wheel', onWheel, { capture: true, passive: false });
            };
            window.addEventListener('keydown', (event) => safe(() => {
              if (!['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End'].includes(event.key)) return;
              safe(guardReel);
              const target = event.target;
              if (target instanceof Element && target.closest(SEL.textInput)) return;
              if (!scrollsFreely(target)) stop(event);
            }), true);
            // Прокрутка не пальцем: автопереход, кнопки, скрипты сайта.
            window.addEventListener('scroll', (event) => safe(() => {
              if (!lock || !lock.strict) return;
              const target = event.target === document ? root() : event.target;
              if (target !== lock.scroller) return;
              guardReel();
              if (lock && Date.now() - lock.at >= LIMITS.settleMs) restoreReel();
            }), true);
            window.addEventListener('play', (event) => safe(() => {
              const state = event.target instanceof HTMLVideoElement ? videos.get(event.target) : null;
              if (state) {
                state.suspended = false;
                // Небольшая пауза: просмотрщик может выезжать из-за края экрана.
                if (state.visible === false && state.forced < LIMITS.offscreenPauses) {
                  state.forced += 1;
                  setTimeout(() => safe(() => { if (state.visible === false) suspend(event.target); }), LIMITS.maxWaitMs);
                }
              }
              guardReel();
              if (lock && lock.strict && event.target !== lock.video && lock.scroller.contains(event.target)
                && !lock.item.contains(event.target)) event.target.pause();
            }), true);

            // --- Очередь изменений: только добавленные узлы ---
            const added = new Set();
            let removed = false;
            let timer = null;
            let firstAt = 0;
            let lastAt = 0;

            const schedule = () => {
              lastAt = Date.now();
              if (timer !== null) return;
              firstAt = lastAt;
              timer = setTimeout(tick, LIMITS.debounceMs);
            };

            const tick = () => {
              const now = Date.now();
              const wait = Math.min(lastAt + LIMITS.debounceMs, firstAt + LIMITS.maxWaitMs) - now;
              if (wait > 0) { timer = setTimeout(tick, wait); return; }
              timer = null;
              flush();
            };

            const flush = () => {
              ensureStyle();
              if (safe(guardRoute) || !document.body) return;
              let nodes = [];
              if (readRoute()) { // новый экран: один полный проход, дальше только добавленное
                retry.clear();
                nodes = [document.body];
              } else {
                nodes = [...added].filter((node) => {
                  if (!node.isConnected) return false;
                  for (let el = node.parentNode; el; el = el.parentNode) if (added.has(el)) return false; // учтён вместе с родителем
                  return true;
                });
              }
              const guard = removed || (!!lock && nodes.some((node) => node.nodeType === Node.ELEMENT_NODE));
              added.clear();
              removed = false;

              const inFeed = route === 'feed' && (CFG.ads || CFG.suggested);
              const dirty = new Map(); // пост -> добавленные в него узлы
              let sawVideo = false;
              for (const node of nodes) {
                const el = node.nodeType === Node.ELEMENT_NODE ? node : null;
                if (el) {
                  for (const v of el.matches('video') ? [el] : el.getElementsByTagName('video')) { sawVideo = true; safe(() => watchVideo(v)); }
                }
                if (inFeed) {
                  const article = (el || node.parentElement).closest('article');
                  if (article) dirty.set(article, [...(dirty.get(article) || []), node]);
                  else if (el) {
                    for (const inner of el.getElementsByTagName('article')) {
                      if (!checked.has(inner) || verdicts.has(inner)) dirty.set(inner, [inner]);
                    }
                  }
                }
                safe(() => scanLabels(node));
              }
              if (dirty.size > 0) safe(() => checkArticles(dirty));
              if (nodes.length > 0) safe(retryLabels);
              if (guard || sawVideo) safe(guardReel);
              safe(checkScreen);
            };

            const onMutations = (records) => {
              ensureStyle();
              const moved = location.pathname !== path;
              const wantText = lock || (route !== 'direct' && route !== 'other');
              for (const record of records) {
                if (lock && record.removedNodes.length > 0) removed = true;
                for (const node of record.addedNodes) {
                  if (node.nodeType === Node.ELEMENT_NODE) added.add(node);
                  else if (wantText && node.nodeType === Node.TEXT_NODE && node.nodeValue.length > 2 && node.nodeValue.length <= 60) added.add(node);
                }
              }
              if (added.size > 0 || removed || moved) schedule();
            };

            // Тап по запрещённой ссылке превращаем в обычный переход: его отменит WKNavigationDelegate и покажет тост.
            window.addEventListener('click', (event) => safe(() => {
              const link = event.target instanceof Element ? event.target.closest('a[href]') : null;
              if (!link) return;
              const url = new URL(link.href, location.href);
              if (!isInstagram(url.hostname)) return;
              const author = url.pathname.match(/^\/([^/]+)\/reels\/?$/i);
              if (lock && author) { // автор рилса: открываем профиль, а не его ленту Reels
                stop(event);
                location.href = '/' + author[1] + '/';
              } else if (lock && reelId(url.pathname) && reelId(url.pathname) !== lock.id) {
                stop(event);
                signalNextReel();
              } else if (isBlocked(url.pathname)) {
                stop(event);
                location.href = url.href;
              }
            }), true);

            // Виден только скрипту приложения: он живёт в отдельном от страницы мире.
            window.noreels = {
              apply: (config) => {
                CFG = config;
                applyFlags();
                for (const el of document.querySelectorAll('article[data-noreels-mode]')) el.removeAttribute('data-noreels-mode');
                path = null; // разобрать экран заново с новыми фильтрами
                for (const article of document.getElementsByTagName('article')) checked.delete(article);
                flush();
              },
              follow: (paths) => {
                const link = paths.map((x) => document.querySelector('a[href="' + x + '"]')).find(Boolean);
                if (link) link.click();
                return !!link;
              }
            };

            applyFlags();
            ensureStyle();
            if (!guardRoute()) readRoute();
            new MutationObserver(onMutations).observe(document, { childList: true, subtree: true });
            window.addEventListener('popstate', schedule);
            const full = () => { path = null; flush(); };
            document.addEventListener('DOMContentLoaded', full);
            window.addEventListener('load', full);
          } catch (_) { /* ошибка инжекта не должна ломать страницу */ }
        })();
        """#
    }
}
