import SwiftUI

enum SettingsKey {
    static let hideExplore = "hideExplore"
    static let hideSuggested = "hideSuggested"
    static let hideAds = "hideAds"
    static let startScreen = "startScreen"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            hideExplore: true, hideSuggested: true, hideAds: true,
            startScreen: StartScreen.direct.rawValue,
        ])
    }
}

enum StartScreen: String, CaseIterable, Identifiable {
    case direct, feed

    var id: Self { self }
    var title: String { self == .direct ? "Direct" : "Лента" }
    var url: URL { self == .direct ? URLPolicy.direct : URLPolicy.feed }
}

struct SettingsView: View {
    @AppStorage(SettingsKey.hideExplore) private var hideExplore = true
    @AppStorage(SettingsKey.hideSuggested) private var hideSuggested = true
    @AppStorage(SettingsKey.hideAds) private var hideAds = true
    @AppStorage(SettingsKey.startScreen) private var startScreen = StartScreen.direct
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Прятать Explore", isOn: $hideExplore)
                    Toggle("Прятать рекомендации", isOn: $hideSuggested)
                    Toggle("Прятать рекламу", isOn: $hideAds)
                } header: {
                    Text("Фильтры")
                } footer: {
                    Text("Reels выключены всегда. Поиск в Instagram живёт внутри Explore: если он нужен, выключи первый тоггл, и в нижней панели появится кнопка «Поиск».")
                }
                Section("Запуск") {
                    Picker("Стартовый экран", selection: $startScreen) {
                        ForEach(StartScreen.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}
