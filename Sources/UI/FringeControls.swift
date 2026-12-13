import SwiftUI

/// Red and blue channel offsets, tuned by eye against an alignment pattern on the glasses.
struct FringeControls: View {
    @Bindable var model: AppModel
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("تصحيح حواف الألوان (CA)", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("طبّقه على الفيديو", isOn: $model.correctVideoFringes)
                Toggle("اعرض نمط المعايرة على النظارة", isOn: $model.calibrating)
                row("أحمر أفقي", $model.settings.redX)
                row("أحمر عمودي", $model.settings.redY)
                row("أزرق أفقي", $model.settings.blueX)
                row("أزرق عمودي", $model.settings.blueY)
                row("أحمر باتجاه الأطراف", $model.settings.redRadial)
                row("أزرق باتجاه الأطراف", $model.settings.blueRadial)
                Button("صفّر التصحيح") { model.settings = CorrectionSettings() }
            }
            .padding(.top, 8)
        }
        .onChange(of: expanded) { _, open in
            if !open { model.calibrating = false }
        }
    }

    private func row(_ title: String, _ value: Binding<Float>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%+.1f px", value.wrappedValue)).monospacedDigit()
            }
            .font(.subheadline)
            HStack {
                Button { nudge(value, -0.1) } label: { Image(systemName: "minus") }
                Slider(value: value, in: -8...8)
                Button { nudge(value, 0.1) } label: { Image(systemName: "plus") }
            }
            .buttonStyle(.bordered)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func nudge(_ value: Binding<Float>, _ step: Float) {
        let moved = ((value.wrappedValue + step) * 10).rounded() / 10
        value.wrappedValue = min(max(moved, -8), 8)
    }
}
