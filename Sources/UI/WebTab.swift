import SwiftUI
import UIKit
import WebKit

/// YouTube inside the app, plus shortcuts to the official apps. The glasses mirror the
/// phone here, so none of the video processing applies to this picture.
struct WebTab: View {
    @State private var browser = Browser()
    @State private var message: String?

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { browser.view.goBack() } label: { Image(systemName: "chevron.backward") }
                Button { browser.view.reload() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
                Button("تطبيق يوتيوب") { open("youtube://", "يوتيوب") }
                Button("نتفلكس") { open("nflx://", "نتفلكس") }
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)

            Text(message ?? "النظارة هون بتعرض شاشة التلفون. لفّ التلفون بالعرض وكبّر الفيديو.")
                .font(.caption)
                .foregroundStyle(.secondary)

            BrowserView(browser: browser)
        }
    }

    private func open(_ address: String, _ name: String) {
        guard let url = URL(string: address) else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            Task { @MainActor in
                message = opened ? nil : "تطبيق \(name) مو منزّل على التلفون"
            }
        }
    }
}

@MainActor
private final class Browser {
    lazy var view: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsBackForwardNavigationGestures = true
        if let url = URL(string: "https://m.youtube.com/") {
            view.load(URLRequest(url: url))
        }
        return view
    }()
}

private struct BrowserView: UIViewRepresentable {
    let browser: Browser

    func makeUIView(context: Context) -> WKWebView { browser.view }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
