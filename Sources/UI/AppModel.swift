import AVFAudio
import Observation
import UIKit

/// What the glasses show.
enum ScreenMode: String, CaseIterable, Identifiable {
    case patterns = "أنماط الفحص"
    case browser = "متصفح مصحح"
    case direct = "متصفح مباشر"

    var id: String { rawValue }
}

/// State shared by the phone controls and the renderer. Both run on the main actor,
/// so a slider change is used by the very next frame.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var settings = CorrectionSettings() {
        didSet { save() }
    }
    var screenMode: ScreenMode = .browser
    var calibration = Calibration()
    let browser = BrowserController()
    var pattern: TestPattern = .alignment
    var filter: ResampleFilter = .catmullRom
    var compare: CompareMode = .corrected
    var holdingOriginal = false
    var display: DisplayInfo?
    var selfTest: [String] = []
    private(set) var events: [String] = []

    let stats = FrameStats()
    private let storageKey = "correction.settings.v1"

    private init() {
        browser.correction = { [unowned self] in
            // The same values the shader gets; zero while "original" is shown.
            let u = uniforms()
            if u.compareMode == CompareMode.original.rawValue { return ([0, 0, 0], [0, 0, 0]) }
            return ([u.redOffset.x, u.redOffset.y, u.redRadial], [u.blueOffset.x, u.blueOffset.y, u.blueRadial])
        }
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(CorrectionSettings.self, from: data) {
            settings = saved
        }
    }

    func startCalibration() {
        guard let size = display?.drawable else { return }
        calibration.point = 0
        calibration.editingBlue = false
        calibration.seed(redOffset: SIMD2(settings.redX, settings.redY), redRadial: settings.redRadial,
                         blueOffset: SIMD2(settings.blueX, settings.blueY), blueRadial: settings.blueRadial,
                         width: Float(size.width), height: Float(size.height))
        calibration.active = true
    }

    func finishCalibration(save: Bool) {
        calibration.active = false
        guard save, let size = display?.drawable else { return }
        let width = Float(size.width)
        let height = Float(size.height)
        let red = Calibration.fit(calibration.red, width: width, height: height)
        let blue = Calibration.fit(calibration.blue, width: width, height: height)
        settings = CorrectionSettings(redX: red.offset.x, redY: red.offset.y,
                                      blueX: blue.offset.x, blueY: blue.offset.y,
                                      redRadial: red.radial, blueRadial: blue.radial)
        log("Calibration saved")
    }

    func uniforms() -> ChromaUniforms {
        ChromaUniforms(
            redOffset: SIMD2(settings.redX, settings.redY),
            blueOffset: SIMD2(settings.blueX, settings.blueY),
            redRadial: settings.redRadial,
            blueRadial: settings.blueRadial,
            filterMode: filter.rawValue,
            // The calibration crosses carry their own offsets and must not be shifted again.
            compareMode: holdingOriginal || calibration.active ? CompareMode.original.rawValue : compare.rawValue)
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

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
