import SwiftUI
import UIKit

struct BrowserControls: View {
    @Bindable var model: AppModel
    @State private var address = ""
    @State private var typed = ""

    var body: some View {
        let browser = model.browser
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("عنوان أو بحث", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .onSubmit { browser.open(address) }
                Button("اذهب") { browser.open(address) }
            }
            HStack {
                Button("رجوع") { browser.back() }
                Button("تقدم") { browser.forward() }
                Button("تحديث") { browser.reload() }
            }
            .buttonStyle(.bordered)
            HStack {
                TextField("اكتب داخل الصفحة", text: $typed)
                    .textFieldStyle(.roundedBorder)
                Button("إرسال") { browser.type(typed); typed = "" }
                Button("Enter") { browser.pressEnter() }
            }
            Touchpad(browser: browser)
                .frame(height: 260)
                .background(Color.gray.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
            Text("إصبع: المؤشر · نقرة: ضغط · إصبعان: تمرير")
                .font(.caption).foregroundStyle(.secondary)
            if model.screenMode == .browser {
                Text("الوضع المصحح: \(Int(browser.snapshotsPerSecond.rounded())) صورة بالثانية. للفيديو استعمل الوضع المباشر.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { address = browser.address }
        .onChange(of: browser.address) { _, new in address = new }
    }
}

private struct Touchpad: UIViewRepresentable {
    let browser: BrowserController

    @MainActor
    final class Coordinator: NSObject {
        let browser: BrowserController
        init(browser: BrowserController) { self.browser = browser }

        @objc func move(_ pan: UIPanGestureRecognizer) {
            let delta = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            browser.moveCursor(dx: delta.x * 3, dy: delta.y * 3)
        }

        @objc func scroll(_ pan: UIPanGestureRecognizer) {
            let delta = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            browser.scroll(dx: -delta.x * 2, dy: -delta.y * 2)
        }

        @objc func tap() { browser.click() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let move = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move))
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.scroll))
        scroll.minimumNumberOfTouches = 2
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        [move, scroll, tap].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
