import SwiftUI

struct CalibrationControls: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("معايرة 9 نقاط").font(.headline)
            if !model.calibration.active {
                Button("ابدأ المعايرة") { model.startCalibration() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.display == nil)
            } else {
                Text("النقطة \(model.calibration.point + 1) من 9 · حرّك الصليب \(model.calibration.editingBlue ? "الأزرق" : "الأحمر") حتى ينطبق على الأخضر")
                    .font(.subheadline)
                VStack(spacing: 6) {
                    button("arrow.up") { model.calibration.nudge(x: 0, y: -1) }
                    HStack(spacing: 40) {
                        button("arrow.left") { model.calibration.nudge(x: -1, y: 0) }
                        button("arrow.right") { model.calibration.nudge(x: 1, y: 0) }
                    }
                    button("arrow.down") { model.calibration.nudge(x: 0, y: 1) }
                }
                .frame(maxWidth: .infinity)
                .environment(\.layoutDirection, .leftToRight)
                HStack {
                    Button("السابقة") { model.calibration.point = (model.calibration.point + 8) % 9 }
                    Button("التالية") { model.calibration.point = (model.calibration.point + 1) % 9 }
                    Button(model.calibration.editingBlue ? "للأحمر" : "للأزرق") { model.calibration.editingBlue.toggle() }
                    Button("خطوة \(String(format: "%.2f", model.calibration.step))") {
                        let step = model.calibration.step
                        model.calibration.step = step == 0.25 ? 0.5 : step == 0.5 ? 1 : 0.25
                    }
                }
                .buttonStyle(.bordered)
                HStack {
                    Button("احسب واحفظ") { model.finishCalibration(save: true) }
                        .buttonStyle(.borderedProminent)
                    Button("إلغاء") { model.finishCalibration(save: false) }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func button(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 52, height: 36) }
            .buttonStyle(.bordered)
            .buttonRepeatBehavior(.enabled)
    }
}
