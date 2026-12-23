import SwiftUI
import UIKit

/// The phone is the mouse and keyboard of the desktop on the glasses.
struct RemoteView: View {
    @Bindable var model: AppModel
    @State private var typed = ""
    @State private var settings = false
    @FocusState private var typing: Bool

    var body: some View {
        let browser = model.browser
        VStack(spacing: 10) {
            HStack {
                Text(model.display == nil ? "وصّل النظارة بالأيفون" : "النظارة متصلة")
                    .font(.headline)
                Spacer()
                Button { settings = true } label: { Label("المعايرة والإعدادات", systemImage: "slider.horizontal.3") }
            }

            Touchpad(browser: browser)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .bottom) {
                    Text("إصبع: المؤشر · نقرة: ضغط · ضغط مطوّل وسحب: إمساك الصفحة · إصبعان: تمرير وتكبير · نقرة بإصبعين: رجوع · 3 أصابع يمين/يسار: تنقل")
                        .font(.caption2).foregroundStyle(.secondary).padding(8)
                        .allowsHitTesting(false)
                }

            HStack {
                icon("chevron.backward") { browser.back() }
                icon("chevron.forward") { browser.forward() }
                icon("arrow.clockwise") { browser.reload() }
                icon("house.fill") { browser.home() }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack {
                icon("gobackward.10") { browser.video(.back) }
                icon("playpause.fill") { browser.video(.toggle) }
                icon("goforward.10") { browser.video(.ahead) }
                icon(browser.cinema ? "tv.fill" : "tv") { browser.toggleCinema() }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack {
                icon("minus.magnifyingglass") { browser.zoomBy(-0.1) }
                Text("\(Int((browser.zoom * 100).rounded()))%").font(.subheadline.monospacedDigit()).frame(width: 64)
                icon("plus.magnifyingglass") { browser.zoomBy(0.1) }
            }
            .environment(\.layoutDirection, .leftToRight)
            if browser.videoBlocked {
                Text("هذا الفيديو يمنع التصحيح، فيظهر كما هو.").font(.caption).foregroundStyle(.orange)
            }

            HStack {
                TextField("اكتب أو ابحث", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .onSubmit { send() }
                Button("بالصفحة") { send() }
                Button("افتح") { browser.open(typed); typed = "" }
                Button { browser.deleteBackward() } label: { Image(systemName: "delete.left") }
            }
        }
        .padding()
        .onChange(of: browser.keyboardRequests) { typing = true }
        .sheet(isPresented: $settings) {
            NavigationStack {
                ControlView(model: model)
                    .toolbar { Button("تم") { settings = false } }
            }
        }
    }

    private func send() {
        if !typed.isEmpty { model.browser.type(typed) }
        model.browser.pressEnter()
        typed = ""
    }

    private func icon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(maxWidth: .infinity, minHeight: 34) }
            .buttonStyle(.bordered)
    }
}

private struct Touchpad: UIViewRepresentable {
    let browser: BrowserController

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let browser: BrowserController
        init(browser: BrowserController) { self.browser = browser }

        @objc func move(_ pan: UIPanGestureRecognizer) {
            let delta = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            // Pointer acceleration: slow is precise, fast crosses the screen.
            let velocity = pan.velocity(in: pan.view)
            let gain = 1.3 + min(hypot(velocity.x, velocity.y) / 450, 3.2)
            browser.moveCursor(dx: delta.x * gain, dy: delta.y * gain)
        }

        private var pinching = false

        @objc func pinch(_ pinch: UIPinchGestureRecognizer) {
            if pinch.state == .ended || pinch.state == .cancelled { pinching = false }
            guard pinch.state == .changed, abs(pinch.scale - 1) > 0.12 else { return }
            pinching = true
            browser.zoomBy(pinch.scale > 1 ? 0.1 : -0.1)
            pinch.scale = 1
        }

        func gestureRecognizer(_ first: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
            first is UIPinchGestureRecognizer || second is UIPinchGestureRecognizer
        }

        @objc func scroll(_ pan: UIPanGestureRecognizer) {
            let delta = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            if pan.state == .began { browser.drag(true) }
            if !pinching { browser.scroll(dx: -delta.x * 2, dy: -delta.y * 2) }
            if pan.state == .ended || pan.state == .cancelled { browser.drag(false) }
        }

        private var last = CGPoint.zero

        /// Press and hold, then move: grab the page and pull it.
        @objc func grab(_ press: UILongPressGestureRecognizer) {
            let point = press.location(in: press.view)
            switch press.state {
            case .began:
                browser.drag(true)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .changed:
                browser.scroll(dx: (last.x - point.x) * 2.5, dy: (last.y - point.y) * 2.5)
            default:
                browser.drag(false)
            }
            last = point
        }

        @objc func tap() {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            browser.click()
        }
        @objc func twoFingerTap() { browser.back() }
        @objc func swipeLeft() { browser.back() }
        @objc func swipeRight() { browser.forward() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let target = context.coordinator
        let move = UIPanGestureRecognizer(target: target, action: #selector(Coordinator.move))
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: target, action: #selector(Coordinator.scroll))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        let tap = UITapGestureRecognizer(target: target, action: #selector(Coordinator.tap))
        let back = UITapGestureRecognizer(target: target, action: #selector(Coordinator.twoFingerTap))
        back.numberOfTouchesRequired = 2
        let left = UISwipeGestureRecognizer(target: target, action: #selector(Coordinator.swipeLeft))
        left.direction = .left
        left.numberOfTouchesRequired = 3
        let right = UISwipeGestureRecognizer(target: target, action: #selector(Coordinator.swipeRight))
        right.direction = .right
        right.numberOfTouchesRequired = 3
        let grab = UILongPressGestureRecognizer(target: target, action: #selector(Coordinator.grab))
        grab.minimumPressDuration = 0.3
        let pinch = UIPinchGestureRecognizer(target: target, action: #selector(Coordinator.pinch))
        pinch.delegate = target
        scroll.delegate = target
        [move, scroll, pinch, grab, tap, back, left, right].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
