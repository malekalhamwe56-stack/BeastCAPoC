import MetalKit
import SwiftUI
import UIKit

struct ControlView: View {
    @Bindable var model: AppModel
    @State private var showRadial = false
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                status

                Picker("على النظارة", selection: $model.screenMode) {
                    ForEach(ScreenMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                Toggle("تصحيح الفيديو داخل الصفحة", isOn: Binding(get: { model.browser.correctVideo }, set: { model.browser.correctVideo = $0 }))

                CalibrationControls(model: model)

                VStack(alignment: .leading, spacing: 4) {
                    LoupeView(model: model)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    Text("Magnified shift preview. Not a view of the glasses.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Picker("Pattern", selection: $model.pattern) {
                    ForEach(TestPattern.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)

                Text("Red").font(.headline)
                OffsetRow(title: "Horizontal (+ right)", value: $model.settings.redX)
                OffsetRow(title: "Vertical (+ down)", value: $model.settings.redY)

                Text("Blue").font(.headline)
                OffsetRow(title: "Horizontal (+ right)", value: $model.settings.blueX)
                OffsetRow(title: "Vertical (+ down)", value: $model.settings.blueY)

                DisclosureGroup("Radial (for fringes that grow towards the edges)", isExpanded: $showRadial) {
                    OffsetRow(title: "Red, outward at side edge", value: $model.settings.redRadial)
                    OffsetRow(title: "Blue, outward at side edge", value: $model.settings.blueRadial)
                }

                Text("Resampling").font(.headline)
                Picker("Resampling", selection: $model.filter) {
                    ForEach(ResampleFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                diagnostics
                actions
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) { compareBar }
    }

    private var status: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 4) {
                if let display = model.display {
                    Text("External display: \(display.headline)").font(.headline)
                    if !display.matchesOutputMode {
                        Text("Warning: render size differs from the output mode.")
                            .foregroundStyle(.orange)
                    }
                    if display.isVeryWide {
                        Text("Very wide mode detected. Switch the glasses to normal 2D for this test.")
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("No external display").font(.headline)
                    Text("Connect the glasses by USB-C.").foregroundStyle(.secondary)
                }
                Text("Audio output: \(model.audioOutputs)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var diagnostics: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(model.stats.snapshot().summary)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Reset") { model.settings = CorrectionSettings() }
                Button("GPU self-test") { model.selfTest = GPUSelfTest.run() }
                Button(copied ? "Copied" : "Copy report") {
                    UIPasteboard.general.string = model.report()
                    copied = true
                }
            }
            .buttonStyle(.bordered)

            ForEach(model.selfTest, id: \.self) { line in
                Text(line)
                    .font(.caption.monospaced())
                    .foregroundStyle(line.hasPrefix("PASS") ? Color.green : Color.red)
            }
        }
    }

    private var compareBar: some View {
        VStack(spacing: 8) {
            Picker("Compare", selection: $model.compare) {
                ForEach(CompareMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            Text(model.holdingOriginal ? "Showing original" : "Hold here to see original")
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.gray.opacity(model.holdingOriginal ? 0.5 : 0.25),
                            in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 3600, maximumDistance: 80) {
                } onPressingChanged: { pressing in
                    model.holdingOriginal = pressing
                }
        }
        .padding()
        .background(.bar)
    }
}

/// Slider with 0.1 px nudge buttons, usable while peeking under the glasses.
private struct OffsetRow: View {
    let title: String
    @Binding var value: Float
    private let range: ClosedRange<Float> = -8...8

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%+.2f px", value)).monospacedDigit()
            }
            .font(.subheadline)

            HStack {
                nudge("minus", by: -0.1)
                Slider(value: $value, in: range)
                nudge("plus", by: 0.1)
            }
        }
    }

    private func nudge(_ icon: String, by step: Float) -> some View {
        Button {
            let moved = ((value + step) * 100).rounded() / 100
            value = min(max(moved, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: icon).frame(width: 28, height: 28)
        }
        .buttonStyle(.bordered)
    }
}

/// The same shader on a tiny render target, shown enlarged without smoothing.
private struct LoupeView: UIViewRepresentable {
    let model: AppModel

    final class Coordinator {
        var renderer: CorrectionRenderer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MetalCore.shared?.device)
        view.colorPixelFormat = MetalCore.pixelFormat
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 96, height: 54)
        view.layer.magnificationFilter = .nearest
        view.preferredFramesPerSecond = 15
        if let core = MetalCore.shared {
            let renderer = CorrectionRenderer(role: .loupe, core: core, model: model)
            context.coordinator.renderer = renderer
            view.delegate = renderer
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
