import Observation
import SwiftUI

/// State shared by the phone controls and the renderers. All of it lives on the main actor,
/// so a slider change is used by the very next frame.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    // Video
    let cinema = CinemaPlayer()
    var picture = PictureSettings() {
        didSet { store(picture, pictureKey) }
    }

    // Colour-fringe (chromatic aberration) correction
    var settings = CorrectionSettings() {
        didSet { store(settings, fringeKey) }
    }
    var correctVideoFringes = true
    var calibrating = false {
        didSet { onScreenContentChange?(screenContent) }
    }
    var pattern: TestPattern = .alignment
    var filter: ResampleFilter = .catmullRom
    var compare: CompareMode = .corrected
    var holdingOriginal = false

    // Screens
    var tab: AppTab = .cinema {
        didSet { onScreenContentChange?(screenContent) }
    }
    var screenContent: ScreenContent {
        if tab == .web { return .mirror }
        return calibrating ? .patterns : .cinema
    }
    /// Lets the external scene hand the glasses back to mirroring.
    @ObservationIgnored var onScreenContentChange: ((ScreenContent) -> Void)?
    var display: DisplayInfo?
    let stats = FrameStats()

    private let pictureKey = "xrcinema.picture.v1"
    private let fringeKey = "xrcinema.fringe.v1"

    private init() {
        if let saved: PictureSettings = load(pictureKey) { picture = saved }
        if let saved: CorrectionSettings = load(fringeKey) { settings = saved }
    }

    func uniforms() -> ChromaUniforms {
        ChromaUniforms(
            redOffset: SIMD2(settings.redX, settings.redY),
            blueOffset: SIMD2(settings.blueX, settings.blueY),
            redRadial: settings.redRadial,
            blueRadial: settings.blueRadial,
            filterMode: filter.rawValue,
            compareMode: holdingOriginal ? CompareMode.original.rawValue : compare.rawValue)
    }

    func log(_ message: String) {
        print(message)
    }

    private func store(_ value: some Encodable, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func load<Value: Decodable>(_ key: String) -> Value? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }
}
