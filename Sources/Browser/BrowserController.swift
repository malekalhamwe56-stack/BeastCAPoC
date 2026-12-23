import Metal
import Observation
import QuartzCore
import UIKit
import WebKit

/// One web view that lives in the window on the glasses and is driven from the phone.
///
/// Corrected mode: the page is snapshotted, turned into a texture and drawn through the shader.
/// That is a few frames per second to about 20, fine for reading, not for video.
/// Direct mode: the web view itself is shown, smooth but uncorrected.
@MainActor
@Observable
final class BrowserController: NSObject, WKNavigationDelegate, WKUIDelegate {
    var address = "https://duckduckgo.com/"
    private(set) var snapshotsPerSecond = 0.0

    @ObservationIgnored private var web: WKWebView?
    @ObservationIgnored private let cursorView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 14))
    @ObservationIgnored private var cursor = CGPoint(x: 200, y: 200)
    @ObservationIgnored private var texture: (any MTLTexture)?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var lastStart = 0.0

    private let zoom: CGFloat = 1.5
    private let minimumInterval = 0.05

    var webView: WKWebView {
        if let web { return web }
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.pageZoom = zoom
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isOpaque = true
        cursorView.backgroundColor = .systemYellow
        cursorView.layer.cornerRadius = 7
        cursorView.center = cursor
        view.addSubview(cursorView)
        web = view
        open(address)
        return view
    }

    func open(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var url: URL?
        if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") {
            url = URL(string: trimmed)
        } else if trimmed.contains("."), !trimmed.contains(" ") {
            url = URL(string: "https://" + trimmed)
        }
        if url == nil {
            var search = URLComponents(string: "https://duckduckgo.com/")
            search?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
            url = search?.url
        }
        if let url { webView.load(URLRequest(url: url)) }
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }
    func reload() { webView.reload() }

    func moveCursor(dx: CGFloat, dy: CGFloat) {
        let bounds = webView.bounds
        cursor.x = min(max(cursor.x + dx, 0), max(bounds.width - 1, 0))
        cursor.y = min(max(cursor.y + dy, 0), max(bounds.height - 1, 0))
        cursorView.center = cursor
    }

    /// iOS apps cannot synthesise touches, so clicks and scrolling go through JavaScript.
    /// Content inside frames from another site does not respond to these.
    func click() {
        run("""
        (function(x,y){var e=document.elementFromPoint(x,y);if(!e)return;
        if(e.focus)e.focus();e.click();})(\(cursor.x / zoom),\(cursor.y / zoom))
        """)
    }

    func scroll(dx: CGFloat, dy: CGFloat) {
        run("""
        (function(x,y,dx,dy){var e=document.elementFromPoint(x,y);
        while(e&&e!==document.body&&e!==document.documentElement){
          var s=getComputedStyle(e);
          if(/(auto|scroll)/.test(s.overflowY)&&e.scrollHeight>e.clientHeight){e.scrollBy(dx,dy);return;}
          e=e.parentElement;}
        window.scrollBy(dx,dy);})(\(cursor.x / zoom),\(cursor.y / zoom),\(dx),\(dy))
        """)
    }

    func type(_ text: String) {
        guard let data = try? JSONEncoder().encode(text),
              let quoted = String(data: data, encoding: .utf8) else { return }
        run("document.execCommand('insertText',false,\(quoted))")
    }

    func pressEnter() {
        run("""
        (function(){var e=document.activeElement;if(!e)return;
        var go=e.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,bubbles:true}));
        if(go&&e.form)e.form.requestSubmit();})()
        """)
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    /// Latest page picture at exactly `width` x `height`; starts the next snapshot when due.
    func frame(width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        let now = CACurrentMediaTime()
        if !busy, now - lastStart >= minimumInterval, let web, web.window != nil, !web.bounds.isEmpty {
            busy = true
            let previous = lastStart
            lastStart = now
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = false
            Task { @MainActor in
                defer { busy = false }
                guard let image = try? await web.takeSnapshot(configuration: configuration),
                      let cgImage = image.cgImage else { return }
                texture = makeTexture(cgImage, width: width, height: height, core: core)
                if previous > 0 { snapshotsPerSecond = 1 / max(now - previous, 0.001) }
            }
        }
        guard let texture, texture.width == width, texture.height == height else { return nil }
        return texture
    }

    private func makeTexture(_ image: CGImage, width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // The snapshot holds page content only, so the cursor is drawn here (origin bottom-left).
        if let web, !web.bounds.isEmpty {
            let scale = CGFloat(width) / web.bounds.width
            context.setFillColor(UIColor.systemYellow.cgColor)
            context.fillEllipse(in: CGRect(x: cursor.x * scale - 7, y: CGFloat(height) - cursor.y * scale - 7,
                                           width: 14, height: 14))
        }
        guard let data = context.data else { return nil }
        return core.makeTexture(width: width, height: height, bytes: data, bytesPerRow: context.bytesPerRow)
    }

    // MARK: WebKit

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let url = webView.url { address = url.absoluteString }
    }

    /// Links that ask for a new window open in the same one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}
