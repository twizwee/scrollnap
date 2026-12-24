import SwiftUI

struct ContentView: View {
    @AppStorage(SettingsKey.hideExplore) private var hideExplore = true
    @AppStorage(SettingsKey.hideSuggested) private var hideSuggested = true
    @AppStorage(SettingsKey.hideAds) private var hideAds = true
    // Не раньше первого экрана: WKWebView, созданный в App.init (до UIApplication), падает на первом касании.
    @StateObject private var model = ContentView.makeModel()
    @State private var showSettings = false

    private var filters: ContentFilters {
        ContentFilters(hideExplore: hideExplore, hideSuggested: hideSuggested, hideAds: hideAds)
    }

    var body: some View {
        VStack(spacing: 0) {
            InstagramWebView(model: model)
                .overlay(alignment: .top) { LoadingBar(state: model.loading) }
                .overlay(alignment: .bottom) { ToastView(state: model.toasts) }
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        // Клавиатуру обрабатывает сам WKWebView, нижняя панель остаётся под ней.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onChange(of: filters) { _, new in model.apply(new) }
        .alert(
            "Открыть вне Scrollnap?",
            isPresented: Binding(get: { model.externalLink != nil }, set: { if !$0 { model.externalLink = nil } }),
            presenting: model.externalLink
        ) { url in
            Button("Открыть") { UIApplication.shared.open(url) }
            Button("Отмена", role: .cancel) {}
        } message: { url in
            Text(URLPolicy.displayName(url))
        }
    }

    private static func makeModel() -> WebModel {
        let defaults = UserDefaults.standard
        let start = defaults.string(forKey: SettingsKey.startScreen).flatMap(StartScreen.init) ?? .direct
        return WebModel(
            filters: ContentFilters(
                hideExplore: defaults.bool(forKey: SettingsKey.hideExplore),
                hideSuggested: defaults.bool(forKey: SettingsKey.hideSuggested),
                hideAds: defaults.bool(forKey: SettingsKey.hideAds)
            ),
            startURL: start.url
        )
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.visible(hideExplore: hideExplore)) { tab in
                barButton(tab.title, icon: tab.icon, active: tab == model.tab) {
                    model.select(tab)
                }
            }
            barButton("Настройки", icon: "gearshape", active: showSettings) { showSettings = true }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .overlay(alignment: .top) { Divider() }
    }

    private func barButton(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20)).frame(height: 24)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? .white : .gray)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
