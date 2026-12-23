import Metal
import Observation
import QuartzCore
import UIKit
import WebKit

enum VideoCommand: String { case toggle, back, ahead }

/// The desktop shown on the glasses: a toolbar and one web view, driven by the phone.
///
/// Pages are snapshotted and drawn through the Metal shader. A playing video cannot be
/// snapshotted, so while there is one the web view is shown live and the video itself is
/// corrected inside the page (WebScripts.video).
@MainActor
@Observable
final class BrowserController: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply {
    private(set) var address = ""
    private(set) var cinema = false
    private(set) var videoBlocked = false
    /// Goes up each time a text field on the glasses is clicked, so the phone opens its keyboard.
    private(set) var keyboardRequests = 0
    var correctVideo = true

    /// Current correction, in glasses pixels: offset x, offset y, radial for red and blue.
    @ObservationIgnored var correction: () -> (red: [Float], blue: [Float]) = { ([0, 0, 0], [0, 0, 0]) }
    @ObservationIgnored var cursorChanged: (CGPoint, CursorShape, Bool) -> Void = { _, _, _ in }
    /// Whether the content under the pointer is dark, so the pointer can contrast with it.
    @ObservationIgnored private var onDark = false
    @ObservationIgnored private var picture: CGContext?
    @ObservationIgnored private var lastSample = 0.0
    /// Addresses already reloaded by the app itself, see decidePolicyFor.
    @ObservationIgnored private var forced: Set<URL> = []
    @ObservationIgnored var clicked: () -> Void = {}
    @ObservationIgnored private var shape = CursorShape.arrow
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private(set) var cursor = CGPoint(x: 640, y: 360)

    @ObservationIgnored private let desk = UIView()
    @ObservationIgnored private let toolbar = UIView()
    @ObservationIgnored private let addressLabel = UILabel()
    @ObservationIgnored private let clockLabel = UILabel()
    @ObservationIgnored private var buttons: [(UIView, () -> Void)] = []
    @ObservationIgnored private var web: WKWebView?
    @ObservationIgnored private var texture: (any MTLTexture)?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var lastStart = 0.0
    @ObservationIgnored private var lastVideo = 0.0
    @ObservationIgnored private var lastHover = 0.0
    @ObservationIgnored private var pixelsPerPoint: CGFloat = 1

    private(set) var zoom: CGFloat = BrowserController.savedZoom
    private static var savedZoom: CGFloat {
        let value = UserDefaults.standard.double(forKey: "browser.zoom")
        return value > 0 ? value : 1.25
    }
    @ObservationIgnored private let token = UUID().uuidString
    @ObservationIgnored private let zoomLabel = UILabel()
    private let barHeight: CGFloat = 56

    var videoActive: Bool { CACurrentMediaTime() - lastVideo < 1.2 }
    private var barShown: CGFloat { cinema ? 0 : barHeight }

    /// The view to place in the window on the glasses.
    func rootView() -> UIView {
        if web != nil { return desk }
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .defaultClient, name: "beast")
        configuration.userContentController.addUserScript(WKUserScript(
            source: WebScripts.video.replacingOccurrences(of: "__TOKEN__", with: token), injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.pageZoom = zoom
        view.scrollView.contentInsetAdjustmentBehavior = .never
        web = view
        desk.backgroundColor = .black
        desk.addSubview(view)
        buildToolbar()
        home()
        return desk
    }

    private func buildToolbar() {
        toolbar.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 1)
        desk.addSubview(toolbar)
        let items: [(String, () -> Void)] = [
            ("chevron.backward", { [weak self] in self?.back() }),
            ("chevron.forward", { [weak self] in self?.forward() }),
            ("arrow.clockwise", { [weak self] in self?.reload() }),
            ("house.fill", { [weak self] in self?.home() }),
            ("keyboard", { [weak self] in self?.keyboardRequests += 1 }),
            ("tv", { [weak self] in self?.toggleCinema() }),
            ("minus.magnifyingglass", { [weak self] in self?.zoomBy(-0.1) }),
            ("plus.magnifyingglass", { [weak self] in self?.zoomBy(0.1) }),
        ]
        for (icon, action) in items {
            let image = UIImageView(image: UIImage(systemName: icon))
            image.tintColor = .white
            image.contentMode = .center
            image.backgroundColor = UIColor(white: 1, alpha: 0.1)
            image.layer.cornerRadius = 12
            toolbar.addSubview(image)
            buttons.append((image, action))
        }
        zoomLabel.text = "\(Int((zoom * 100).rounded()))%"
        for label in [addressLabel, clockLabel, zoomLabel] {
            label.textColor = .white
            label.font = .systemFont(ofSize: 20)
            label.textAlignment = .center
            toolbar.addSubview(label)
        }
        addressLabel.backgroundColor = UIColor(white: 1, alpha: 0.06)
        addressLabel.layer.cornerRadius = 12
        addressLabel.clipsToBounds = true
    }

    /// Called when the window on the glasses is laid out, and when cinema changes.
    func layout(size: CGSize, pixelsPerPoint: CGFloat) {
        self.pixelsPerPoint = pixelsPerPoint
        desk.frame = CGRect(origin: .zero, size: size)
        arrange()
    }

    private func arrange() {
        let size = desk.bounds.size
        guard size.width > 0 else { return }
        toolbar.isHidden = cinema
        toolbar.frame = CGRect(x: 0, y: 0, width: size.width, height: barHeight)
        web?.frame = CGRect(x: 0, y: barShown, width: size.width, height: size.height - barShown)
        for (index, button) in buttons.enumerated() {
            button.0.frame = CGRect(x: 10 + CGFloat(index) * 68, y: 6, width: 60, height: 44)
        }
        let left = 10 + CGFloat(buttons.count) * 68
        clockLabel.frame = CGRect(x: size.width - 100, y: 6, width: 90, height: 44)
        addressLabel.frame = CGRect(x: left + 8, y: 6, width: max(size.width - left - 200, 0), height: 44)
        zoomLabel.frame = CGRect(x: size.width - 186, y: 6, width: 80, height: 44)
        moveCursor(dx: 0, dy: 0)
    }

    // MARK: Commands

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
        if let url { web?.load(URLRequest(url: url)) }
    }

    func home() { web?.loadHTMLString(WebScripts.home, baseURL: nil) }
    func back() { web?.goBack() }
    func forward() { web?.goForward() }
    func reload() { web?.reload() }

    func toggleCinema() {
        cinema.toggle()
        arrange()
    }

    func video(_ command: VideoCommand) {
        web?.evaluateJavaScript("window.__beastVideo('\(command.rawValue)')", in: nil, in: .defaultClient,
                                completionHandler: nil)
    }

    /// Page size, like zoom in a desktop browser. 1 is 100%.
    func zoomBy(_ step: CGFloat) {
        zoom = min(max(((zoom + step) * 10).rounded() / 10, 0.5), 3)
        web?.pageZoom = zoom
        zoomLabel.text = "\(Int((zoom * 100).rounded()))%"
        UserDefaults.standard.set(Double(zoom), forKey: "browser.zoom")
    }

    func moveCursor(dx: CGFloat, dy: CGFloat) {
        let size = desk.bounds.size
        cursor.x = min(max(cursor.x + dx, 0), max(size.width - 1, 0))
        cursor.y = min(max(cursor.y + dy, 0), max(size.height - 1, 0))
        sampleUnderCursor()
        showCursor()
        let now = CACurrentMediaTime()
        if !dragging, now - lastHover > 0.06, dx != 0 || dy != 0 {
            lastHover = now
            hover()
        }
    }

    /// Picks the pointer for what is underneath, and highlights it.
    private func hover() {
        var overButton = false
        for (view, _) in buttons {
            let inside = !cinema && view.frame.contains(cursor)
            view.backgroundColor = UIColor(white: 1, alpha: inside ? 0.3 : 0.1)
            overButton = overButton || inside
        }
        if cursor.y < barShown {
            setShape(overButton || addressLabel.frame.contains(cursor) ? .hand : .arrow)
            run(Self.highlight + "(null)")
            return
        }
        let script = """
        (function(){var e=\(Self.target)(\(pagePoint),['pointerover','pointermove','mouseover','mousemove']);
        var c=e&&(e.closest('a[href],button,summary,label,select,input[type=button],input[type=submit],input[type=checkbox],input[type=radio],[role=button],[role=link],[role=tab],[role=menuitem],[onclick]')
        ||(getComputedStyle(e).cursor==='pointer'?e:null));\(Self.highlight)(c);return !!c;})()
        """
        web?.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self, cursor.y >= barShown else { return }
            setShape(result as? Bool == true ? .hand : .arrow)
        }
    }

    private func showCursor() {
        cursorChanged(cursor, dragging ? .grab : shape, onDark)
    }

    private func sampleUnderCursor() {
        let now = CACurrentMediaTime()
        // While pages are being snapshotted, read the latest picture.
        if now - lastStart < 0.3, let picture, let data = picture.data, !desk.bounds.isEmpty {
            let scale = CGFloat(picture.width) / desk.bounds.width
            let pixels = data.assumingMemoryBound(to: UInt8.self)
            judge(pixels, width: picture.width, height: picture.height, stride: picture.bytesPerRow,
                  around: CGPoint(x: (cursor.x + 8) * scale, y: (cursor.y + 10) * scale), radius: Int(14 * scale))
            return
        }
        // Live web view (video or direct mode): take a small picture around the pointer.
        guard now - lastSample > 0.15, let web, cursor.y >= barShown else { return }
        lastSample = now
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: cursor.x - 6, y: cursor.y - barShown - 4, width: 28, height: 28)
            .intersection(web.bounds)
        configuration.afterScreenUpdates = false
        Task { @MainActor in
            guard let image = try? await web.takeSnapshot(configuration: configuration).cgImage,
                  let small = Self.bitmap(width: 16, height: 16) else { return }
            small.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            guard let data = small.data else { return }
            judge(data.assumingMemoryBound(to: UInt8.self), width: 16, height: 16, stride: small.bytesPerRow,
                  around: CGPoint(x: 8, y: 8), radius: 8)
            showCursor()
        }
    }

    /// Average brightness of a square of BGRA pixels, with a margin so the colour does not flicker.
    private func judge(_ pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int, stride rowBytes: Int,
                       around centre: CGPoint, radius: Int) {
        var total = 0.0
        var count = 0.0
        for y in Swift.stride(from: Int(centre.y) - radius, to: Int(centre.y) + radius, by: 3) where y >= 0 && y < height {
            for x in Swift.stride(from: Int(centre.x) - radius, to: Int(centre.x) + radius, by: 3) where x >= 0 && x < width {
                let p = y * rowBytes + x * 4
                total += 0.07 * Double(pixels[p]) + 0.72 * Double(pixels[p + 1]) + 0.21 * Double(pixels[p + 2])
                count += 1
            }
        }
        guard count > 0 else { return }
        let brightness = total / count / 255
        if brightness < 0.42 { onDark = true } else if brightness > 0.52 { onDark = false }
    }

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    private func setShape(_ new: CursorShape) {
        shape = new
        showCursor()
    }

    /// While dragging, the page follows the finger and the pointer is an open hand.
    func drag(_ active: Bool) {
        dragging = active
        showCursor()
        if !active { hover() }
    }

    private static let highlight = """
    (function(n){var o=window.__beastHover;if(o===n)return;
    if(o){o.style.outline=o.__beastOutline||'';}
    window.__beastHover=n;if(n){n.__beastOutline=n.style.outline;n.style.outline='3px solid #5b8cff';}})
    """

    private var pagePoint: String {
        let size = web?.bounds.size ?? .zero
        let fx = cursor.x / max(size.width, 1)
        let fy = (cursor.y - barShown) / max(size.height, 1)
        return "\(fx)*window.innerWidth,\(fy)*window.innerHeight"
    }

    /// Sends mouse events to the element under a point, looking into open shadow roots.
    private static let target = """
    (function(x,y,types){var e=document.elementFromPoint(x,y);
    while(e&&e.shadowRoot){var i=e.shadowRoot.elementFromPoint(x,y);if(!i||i===e)break;e=i;}
    if(!e)return null;
    types.forEach(function(t){e.dispatchEvent(new (t.indexOf('pointer')===0?PointerEvent:MouseEvent)(t,
    {bubbles:true,cancelable:true,composed:true,clientX:x,clientY:y,view:window}));});return e;})
    """

    /// iOS apps cannot synthesise touches, so clicks and scrolling go through JavaScript.
    /// Content inside frames from another site does not respond to these.
    func click() {
        clicked()
        if cursor.y < barShown {
            let point = CGPoint(x: cursor.x, y: cursor.y)
            buttons.first { $0.0.frame.contains(point) }?.1()
            if addressLabel.frame.contains(point) { keyboardRequests += 1 }
            return
        }
        web?.evaluateJavaScript("window.__beastClick(\(pagePoint))", in: nil, in: .defaultClient) { [weak self] result in
            if case .success(let value) = result, value as? Bool == true { self?.keyboardRequests += 1 }
        }
    }

    func scroll(dx: CGFloat, dy: CGFloat) {
        run("""
        (function(x,y,dx,dy){var e=document.elementFromPoint(x,y);
        while(e&&e!==document.body&&e!==document.documentElement){
          var s=getComputedStyle(e);
          if(/(auto|scroll)/.test(s.overflowY)&&e.scrollHeight>e.clientHeight){e.scrollBy(dx,dy);return;}
          e=e.parentElement;}
        window.scrollBy(dx,dy);})(\(pagePoint),\(dx),\(dy))
        """)
    }

    func type(_ text: String) {
        guard let data = try? JSONEncoder().encode(text),
              let quoted = String(data: data, encoding: .utf8) else { return }
        run("document.execCommand('insertText',false,\(quoted))")
    }

    func deleteBackward() { run("document.execCommand('delete')") }

    func pressEnter() {
        run("""
        (function(){var e=document.activeElement;if(!e)return;
        var go=e.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,bubbles:true}));
        if(go&&e.form)e.form.requestSubmit();})()
        """)
    }

    private func run(_ script: String) {
        web?.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: Picture

    /// Latest picture of the desktop at exactly `width` x `height`; starts the next one when due.
    func frame(width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        let now = CACurrentMediaTime()
        if !busy, now - lastStart >= 0.05, let web, desk.window != nil, !web.bounds.isEmpty {
            busy = true
            lastStart = now
            clockLabel.text = Date().formatted(date: .omitted, time: .shortened)
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = false
            Task { @MainActor in
                defer { busy = false }
                guard let image = try? await web.takeSnapshot(configuration: configuration),
                      let cgImage = image.cgImage else { return }
                texture = compose(cgImage, width: width, height: height, core: core)
            }
        }
        guard let texture, texture.width == width, texture.height == height else { return nil }
        return texture
    }

    private func compose(_ page: CGImage, width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        guard !desk.bounds.isEmpty, let context = Self.bitmap(width: width, height: height) else { return nil }
        let scale = CGFloat(width) / desk.bounds.width
        let bar = (barShown * scale).rounded()
        // CoreGraphics counts from the bottom, so the page starts at 0 and the toolbar sits above it.
        context.draw(page, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height) - bar))
        if !cinema {
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            toolbar.layer.render(in: context)
        }
        guard let data = context.data else { return nil }
        picture = context
        sampleUnderCursor()
        showCursor()
        return core.makeTexture(width: width, height: height, bytes: data, bytesPerRow: context.bytesPerRow)
    }

    // MARK: WebKit

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], body["video"] as? Bool == true else {
            replyHandler(nil, nil)
            return
        }
        lastVideo = CACurrentMediaTime()
        videoBlocked = body["blocked"] as? Bool == true
        let values = correction()
        let size = desk.bounds.size
        let reply: [String: Any] = [
            "correct": correctVideo, "cinema": cinema,
            "red": values.red, "blue": values.blue,
            "k": zoom * pixelsPerPoint, "top": barShown * pixelsPerPoint,
            "cw": size.width * pixelsPerPoint, "ch": size.height * pixelsPerPoint,
        ]
        replyHandler(reply, nil)
    }

    /// A tapped link to a site such as YouTube would open its iPhone app (universal links).
    /// Loads started by the app itself never do, so the navigation is cancelled and reloaded here.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let request = navigationAction.request
        guard let url = request.url, let scheme = url.scheme?.lowercased() else { return decisionHandler(.allow) }
        // App schemes such as youtube:// are dropped.
        guard ["http", "https", "about", "blob", "data"].contains(scheme) else { return decisionHandler(.cancel) }
        let leavesSite = url.host != webView.url?.host
        guard scheme.hasPrefix("http"), navigationAction.targetFrame?.isMainFrame == true,
              (request.httpMethod ?? "GET") == "GET", !forced.contains(url),
              navigationAction.navigationType == .linkActivated
                || (navigationAction.navigationType == .other && leavesSite)
        else { return decisionHandler(.allow) }
        forced.insert(url)
        decisionHandler(.cancel)
        webView.load(request)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        forced.removeAll()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let text = webView.url?.absoluteString ?? ""
        address = text == "about:blank" ? "" : text
        addressLabel.text = address.isEmpty ? "الرئيسية" : (webView.url?.host ?? address)
    }

    /// Links that ask for a new window open in the same one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil,
           navigationAction.navigationType == .linkActivated
            || navigationAction.request.url?.host == webView.url?.host {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
