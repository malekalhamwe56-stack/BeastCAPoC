import AVFoundation
import Observation

/// Plays a local video and hands its decoded frames to the renderer.
@MainActor
@Observable
final class CinemaPlayer {
    private(set) var title: String?
    private(set) var problem: String?
    var outputRate = 0.0
    var sourceRate = 0.0

    @ObservationIgnored private(set) var player: AVPlayer?
    @ObservationIgnored private(set) var output: AVPlayerItemVideoOutput?
    @ObservationIgnored private(set) var rotation: Int32 = 0
    @ObservationIgnored private(set) var frameDuration = 1.0 / 30
    /// Changes every time another file is opened.
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private var scopedURL: URL?

    var duration: Double {
        let seconds = player?.currentItem?.duration.seconds ?? 0
        return seconds.isFinite ? seconds : 0
    }

    var position: Double {
        let seconds = player?.currentTime().seconds ?? 0
        return seconds.isFinite ? seconds : 0
    }

    var isPlaying: Bool { (player?.rate ?? 0) != 0 }

    func open(_ url: URL) async {
        close()
        problem = nil
        if url.startAccessingSecurityScopedResource() { scopedURL = url }

        let asset = AVURLAsset(url: url)
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                problem = "هالملف ما فيه فيديو بيقدر الآيفون يشغله"
                return
            }
            let (transform, rate) = try await track.load(.preferredTransform, .nominalFrameRate)
            rotation = Self.quarterTurns(transform)
            frameDuration = rate > 1 ? 1.0 / Double(rate) : 1.0 / 30
        } catch {
            problem = "ما قدرت أفتح الملف: \(error.localizedDescription)"
            return
        }

        // Ask for SDR BT.709 so HDR recordings are tone-mapped instead of washed out.
        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        let item = AVPlayerItem(asset: asset)
        let output = AVPlayerItemVideoOutput(outputSettings: settings)
        item.add(output)

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        let player = AVPlayer(playerItem: item)
        // Keep the picture in this app's renderer rather than handing it to AirPlay.
        player.allowsExternalPlayback = false
        self.player = player
        self.output = output
        generation += 1
        title = url.lastPathComponent
        player.play()
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            if duration > 0 && position >= duration - 0.1 { seek(to: 0) }
            player.play()
        }
    }

    func pause() { player?.pause() }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, min(seconds, duration)), preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func close() {
        player?.pause()
        player = nil
        output = nil
        title = nil
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
        generation += 1
    }

    private static func quarterTurns(_ t: CGAffineTransform) -> Int32 {
        let degrees = atan2(t.b, t.a) * 180 / .pi
        return Int32((Int((degrees / 90).rounded()) + 4) % 4)
    }
}
