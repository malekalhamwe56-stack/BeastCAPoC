import CoreTransferable
import MetalKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video chosen from the photo library, copied so the player can read it.
private struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("picked-" + received.file.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

struct CinemaView: View {
    @Bindable var model: AppModel
    @State private var photo: PhotosPickerItem?
    @State private var browsing = false
    @State private var loading = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header

                if model.display == nil {
                    CinemaPreview(model: model)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                }

                HStack {
                    PhotosPicker(selection: $photo, matching: .videos) {
                        Label("من الصور", systemImage: "photo")
                    }
                    Button { browsing = true } label: {
                        Label("من الملفات", systemImage: "folder")
                    }
                }
                .buttonStyle(.borderedProminent)

                if loading { ProgressView("عم جهّز الفيديو…") }
                if let problem = model.cinema.problem {
                    Text(problem).foregroundStyle(.orange)
                }

                transport
                controls
            }
            .padding()
        }
        .environment(\.layoutDirection, .rightToLeft)
        .fileImporter(isPresented: $browsing, allowedContentTypes: [.movie, .video]) { result in
            if case .success(let url) = result {
                Task { await model.cinema.open(url) }
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            loading = true
            Task {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    await model.cinema.open(movie.url)
                }
                loading = false
                photo = nil
            }
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            if let display = model.display {
                Text("النظارة: \(Int(display.drawable.width))×\(Int(display.drawable.height)) حتى \(display.maximumFPS)Hz")
                    .font(.headline)
            } else {
                Text("ما في نظارة موصولة (معاينة على التلفون)").font(.headline)
            }
            Text("المرسوم \(Int(model.cinema.outputRate.rounded())) فريم/ث • المصدر \(Int(model.cinema.sourceRate.rounded()))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.green)
        }
    }

    private var transport: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            VStack {
                if let title = model.cinema.title {
                    Text(title).font(.caption).lineLimit(1)
                    Slider(
                        value: Binding(get: { model.cinema.position },
                                       set: { model.cinema.seek(to: $0) }),
                        in: 0...max(model.cinema.duration, 1))
                        .environment(\.layoutDirection, .leftToRight)
                    HStack(spacing: 30) {
                        Button { model.cinema.seek(to: model.cinema.position - 10) } label: {
                            Image(systemName: "gobackward.10")
                        }
                        Button { model.cinema.toggle() } label: {
                            Image(systemName: model.cinema.isPlaying ? "pause.fill" : "play.fill")
                        }
                        Button { model.cinema.seek(to: model.cinema.position + 10) } label: {
                            Image(systemName: "goforward.10")
                        }
                    }
                    .font(.title2)
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("سلاسة الحركة (رفع الفريمات)", isOn: $model.picture.smooth)
            Toggle("تصحيح حواف الألوان (من تبويب المعايرة)", isOn: $model.correctVideoFringes)
            slider("الحدة", $model.picture.sharpness, 0...1)
            slider("السطوع", $model.picture.brightness, -0.2...0.2)
            slider("التباين", $model.picture.contrast, 0.7...1.3)
            slider("تشبّع الألوان", $model.picture.saturation, 0...2)
            slider("الدفء", $model.picture.warmth, -1...1)
            slider("غاما", $model.picture.gamma, 0.7...1.4)
            Button("رجّع الصورة للوضع الأصلي") {
                let smooth = model.picture.smooth
                model.picture = PictureSettings()
                model.picture.smooth = smooth
            }
        }
    }

    private func slider(_ title: String, _ value: Binding<Float>, _ range: ClosedRange<Float>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.subheadline)
            Slider(value: value, in: range)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

/// The same renderer on the phone, for trying the app without glasses.
private struct CinemaPreview: UIViewRepresentable {
    let model: AppModel

    final class Coordinator {
        var renderer: CinemaRenderer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MetalCore.shared?.device)
        view.colorPixelFormat = MetalCore.pixelFormat
        view.preferredFramesPerSecond = UIScreen.main.maximumFramesPerSecond
        if let core = MetalCore.shared {
            let renderer = CinemaRenderer(core: core, model: model)
            context.coordinator.renderer = renderer
            view.delegate = renderer
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
