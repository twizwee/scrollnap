[Русский](README.md) | **English**

# Scrollnap (prototype)

Instagram without Reels, Explore, suggested posts or ads: a native iOS shell around the mobile website in a `WKWebView`. A personal prototype, not meant for the App Store.

Unofficial project, not affiliated with Instagram or Meta. Use it at your own risk.

The name under the icon is Scrollnap. The Xcode project and target are called `NoReels`. The app's interface is in Russian only; this page gives a translation next to each label.

Checked by hand on a real iPhone on December 24, 2026.

You enter your login, password and 2FA code only on Instagram's own page. The app does not read, store or send them: the injected JS has no channel back to the app, and there is no backend or analytics. The session (cookies) is kept by WebKit itself in the app's sandbox.

## Install on an iPhone

You need a Mac with Xcode (tested with 27.3), an iPhone with iOS 17 or later, and a cable. A free Apple ID is enough. There is no way to install it without a Mac: this repository has no ready-made file for the iPhone.

1. Get the project: on GitHub, click Code → Download ZIP and unzip it, or run `git clone https://github.com/twizwee/scrollnap.git`. Open `NoReels.xcodeproj` in Xcode. Add your Apple ID: Xcode → Settings → Accounts.
2. Connect the iPhone with a cable, unlock it and tap Trust.
3. On the iPhone, turn on Settings → Privacy & Security → Developer Mode and restart the phone. If the option is missing, it appears after you connect to Xcode for the first time.
4. In Xcode: NoReels target → Signing & Capabilities → Team → "… (Personal Team)". You don't need to change the bundle ID, it becomes unique on its own.
5. Select your iPhone at the top of the window and press ⌘R.
6. If the iPhone says "Untrusted Developer": Settings → General → VPN & Device Management → your Apple ID → Trust. Then run the app again.

With a free Personal Team the app works for 7 days, then you need to press ⌘R again. The session usually survives this. One iPhone can hold at most three apps installed this way.

To keep your team choice out of git, put `DEVELOPMENT_TEAM = your Team ID` in `Config/Signing.local.xcconfig` instead of doing step 4.

## Build for the simulator

```bash
xcodebuild -project NoReels.xcodeproj -scheme NoReels -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

## Tests

```bash
./Tests/run.sh
```

They run on a Mac: the same script in the same WebKit, on mock pages and on public Instagram pages without logging in.

## What it does

- Opens straight in Direct (or in the feed, your choice in the settings). The session is kept between launches.
- Native tab bar: Direct, Лента (Feed), Уведомления (Notifications), Настройки (Settings). The whole app uses one page: switching sections or changing filters does not reload it, and the feed stays where you left it. Inside a chat, tapping Direct goes back to the list; tapping a tab again refreshes that section.
- Videos that are off screen are paused, and so are all videos while the app is in the background. When you come back, only the visible one resumes.
- The Reels feed is always blocked: `/reels/` and the Reels tab on profiles. Explore is blocked by default.
- Single-reel mode: a reel you open from Direct, a profile or the feed plays, but you can't scroll on to the next one. A vertical swipe on the reel never reaches the page, neighbouring reels are hidden, and a jump to another reel ID is cancelled with the message «Следующий рилс выключен» ("Next reel is off"). If the reel can't be held in place, Direct opens instead. After going back, you can open another reel someone sent you.
- Regular navigation is cancelled by `WKNavigationDelegate`; navigation inside the SPA is caught by watching the URL.
- Suggested posts and ads in the feed are hidden by the labels in the post header. In Direct, nothing is hidden based on text.
- External links open in Safari. If a script started the navigation rather than your tap, the app asks first.
- Pull to refresh, a loading bar, and swipes to go back and forward.

## Limitations

- Instagram may show a login check or refuse to work in a WebView. Signing in with a passkey is not supported.
- Selectors and labels (Russian and English) may break when the website changes. Blocking the Reels feed by URL does not depend on the page layout, but keeping an open reel from scrolling does: it relies on the video element and touches.
- Suggested posts and ads are hidden by heuristics, so some may slip through. A post with a Follow button in its header counts as suggested, so a friend's joint post with an author you don't follow may disappear.
- Friends' regular videos stay in the feed, even if Instagram treats them as Reels.
- Instagram's search lives inside Explore. To search for people, turn off «Прятать Explore» (Hide Explore) in the settings: «Поиск» (Search) then appears in the tab bar.
- There are no push notifications; you see new messages only while the app is open.
- Instants are not available in the web version of Instagram, so they are not here either.

## Optimization measurements (December 24, 2026)

| What | Before | After |
|---|---|---|
| Cold start to the login page, median of 7 launches | 2.53 s | 2.54 s |
| Idle, page is quiet: CPU | about 0.1% | 0.1–0.2% |
| Idle, 10 page changes per second: time spent in the app's script | 4–6 ms/s | 1.1–1.3 ms/s |
| Same, instructions in the page process | 84 M/s | 30 M/s |
| Feed scrolling: dropped frames | 0 | 0 |
| Feed scrolling: instructions in the page process | 205 M/s | 157 M/s |
| Main screen redraws per page load | 7–8 | 2 |
| Switching tabs or filters | reload, feed starts over | same page, feed stays in place |

Cold start did not change: almost all of that time goes to the network and Instagram's own redirects. Start time and redraws were measured in the simulator, idle and scrolling in WebKit on a Mac, and tabs on a mock page. No numbers were taken on an iPhone, only a hand check: it felt noticeably faster.

Don't create the `WKWebView` in `App.init`: the app starts about 80 ms faster but crashes on the first touch.

## If Instagram changes its layout

Edit only the `SEL` / `LABELS` / `LIMITS` block in `NoReels/InjectionScript.swift`. The website's bottom bar and the links to Reels and Explore are hidden by CSS (`SEL.webNav`, `SEL.reelsLinks`, `SEL.exploreLinks`); JS does the rest. In a Debug build you can inspect the page from Safari on a Mac: Develop → iPhone → the app's page.

## What's next

1. A FamilyControls shield for the native Instagram app (needs an entitlement).
2. Hard Mode: filters can't be turned off without a delay or a password.
3. Statistics: how many times blocking kicked in, stored only on the device.

## License

MIT, see [LICENSE](LICENSE).
