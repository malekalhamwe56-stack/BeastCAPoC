import AVFAudio
import Observation
import UIKit

/// State shared by the phone controls and the renderer. Both run on the main actor,
/// so a slider change is used by the very next frame.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var settings = CorrectionSettings() {
        didSet { save() }
    }
    var picture = PictureSettings() {
        didSet { savePicture() }
    }
    var correctVideoFringes = true
    var screenContent: ScreenContent = .cinema {
        didSet { onScreenContentChange?(screenContent) }
    }
    /// Lets the external scene hand the glasses back to mirroring.
    @ObservationIgnored var onScreenContentChange: ((ScreenContent) -> Void)?
    let cinema = CinemaPlayer()
    var pattern: TestPattern = .alignment
    var filter: ResampleFilter = .catmullRom
    var compare: CompareMode = .corrected
    var holdingOriginal = false
    var display: DisplayInfo?
    var selfTest: [String] = []
    private(set) var events: [String] = []

    let stats = FrameStats()
    private let storageKey = "correction.settings.v1"

    private let pictureKey = "cinema.picture.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: pictureKey),
           let saved = try? JSONDecoder().decode(PictureSettings.self, from: data) {
            picture = saved
        }
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(CorrectionSettings.self, from: data) {
            settings = saved
        }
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
        let time = Date().formatted(date: .omitted, time: .standard)
        events.append("\(time)  \(message)")
        if events.count > 40 { events.removeFirst() }
    }

    /// Names of the audio outputs. USB-C glasses normally also appear as an audio device,
    /// which is a hint about what is plugged in, not proof.
    var audioOutputs: String {
        let names = AVAudioSession.sharedInstance().currentRoute.outputs
            .map { "\($0.portName) [\($0.portType.rawValue)]" }
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }

    func report() -> String {
        var system = utsname()
        uname(&system)
        let hardware = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }

        return """
        Beast CA proof of concept
        Device: \(hardware), iOS \(UIDevice.current.systemVersion)
        Audio outputs: \(audioOutputs)

        DISPLAY
        \(display?.report ?? "No external display scene")

        SETTINGS (px)
        Red X \(settings.redX), Y \(settings.redY), radial \(settings.redRadial)
        Blue X \(settings.blueX), Y \(settings.blueY), radial \(settings.blueRadial)
        Filter: \(filter.title)

        TIMING
        \(stats.snapshot().summary)

        GPU SELF-TEST
        \(selfTest.isEmpty ? "not run" : selfTest.joined(separator: "\n"))

        EVENTS
        \(events.joined(separator: "\n"))
        """
    }

    private func savePicture() {
        if let data = try? JSONEncoder().encode(picture) {
            UserDefaults.standard.set(data, forKey: pictureKey)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
