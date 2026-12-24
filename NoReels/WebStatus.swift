import Combine
import SwiftUI
import WebKit

/// Прогресс загрузки. Отдельный объект, чтобы его частые изменения перерисовывали только саму полоску.
@MainActor
final class LoadingState: ObservableObject {
    /// nil: ничего не грузится.
    @Published private(set) var progress: Double?
    private var subscription: AnyCancellable?

    func observe(_ webView: WKWebView) {
        // Прогресс приходит десятками раз за загрузку: берём не чаще 10 раз в секунду и шагом 5%.
        let progress = webView.publisher(for: \.estimatedProgress)
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
        subscription = webView.publisher(for: \.isLoading).removeDuplicates()
            .combineLatest(progress) { Self.step(isLoading: $0, progress: $1) }
            .removeDuplicates()
            .sink { [weak self] value in MainActor.assumeIsolated { self?.progress = value } }
    }

    nonisolated static func step(isLoading: Bool, progress: Double) -> Double? {
        isLoading ? (min(max(progress, 0), 1) * 20).rounded(.down) / 20 : nil
    }
}

@MainActor
final class ToastState: ObservableObject {
    @Published private(set) var message: String?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String) {
        if message != text { message = text }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }
}

struct LoadingBar: View {
    @ObservedObject var state: LoadingState

    var body: some View {
        if let progress = state.progress {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(.white)
        }
    }
}

struct ToastView: View {
    @ObservedObject var state: ToastState

    var body: some View {
        ZStack {
            if let message = state.message {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state.message)
        .allowsHitTesting(false)
    }
}
